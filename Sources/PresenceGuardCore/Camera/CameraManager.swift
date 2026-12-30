@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os

/// Synchronous frame consumer executed directly on the camera output queue inside an autoreleasepool.
/// Implementations MUST NOT retain `pixelBuffer` beyond the synchronous call so AVFoundation's
/// buffer pool never stalls and camera frames are never persisted.
public protocol CameraFrameConsumer: AnyObject, Sendable {
    func consumeFrame(_ pixelBuffer: CVPixelBuffer, monotonicTimestamp: TimeInterval)
}

public enum CameraSessionState: Equatable, Sendable {
    case stopped
    case starting
    case running(CameraDeviceInfo)
    case interrupted(String)
    case failed(PresenceError)

    public var isActive: Bool {
        if case .running = self { return true }
        return false
    }
}

public enum CameraEvent: Equatable, Sendable {
    case stateChanged(CameraSessionState)
    case devicesChanged([CameraDeviceInfo])
    case errorOccurred(PresenceError)
    case interruptionEnded
}

public protocol CameraManaging: AnyObject, Sendable {
    var currentState: CameraSessionState { get }
    func availableCameras() -> [CameraDeviceInfo]
    func setFrameConsumer(_ consumer: (any CameraFrameConsumer)?)
    func setEventHandler(_ handler: (@Sendable (CameraEvent) -> Void)?)
    func start(preferredCameraID: String?) async throws
    func stop() async
}

/// Manages AVFoundation camera discovery, capture configuration, frame delivery, and safe resource release.
/// All capture session work runs serially off the main thread.
public final class CameraManager: NSObject, CameraManaging, @unchecked Sendable {
    private let permissionManager: any CameraPermissionManaging
    private let profile: CameraCaptureProfile
    private let clock: any ClockProtocol

    private let sessionQueue = DispatchQueue(label: "com.presenceguard.camera.session", qos: .userInitiated)
    private let outputQueue = DispatchQueue(label: "com.presenceguard.camera.output", qos: .utility)

    private struct ProtectedState {
        var state: CameraSessionState = .stopped
        var activeDeviceID: String?
        var requestedCameraID: String?
        var frameConsumer: (any CameraFrameConsumer)?
        var eventHandler: (@Sendable (CameraEvent) -> Void)?
        var hasDeliveredFirstFrame: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: ProtectedState())

    // Accessed strictly on `sessionQueue`:
    private var captureSession: AVCaptureSession?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var initTimeoutWorkItem: DispatchWorkItem?
    private var deviceNotificationTokens: [NSObjectProtocol] = []
    private var sessionNotificationTokens: [NSObjectProtocol] = []
    private var deviceObserversInstalled = false

    public init(
        permissionManager: any CameraPermissionManaging = CameraPermissionManager(),
        profile: CameraCaptureProfile = .efficientDefault,
        clock: any ClockProtocol = SystemClock()
    ) {
        self.permissionManager = permissionManager
        self.profile = profile
        self.clock = clock
        super.init()
        installDeviceLifecycleObservers()
    }

    deinit {
        for token in deviceNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        deviceNotificationTokens.removeAll()
        for token in sessionNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        sessionNotificationTokens.removeAll()
        if let session = captureSession, session.isRunning {
            session.stopRunning()
        }
    }

    public var currentState: CameraSessionState {
        lock.withLock { $0.state }
    }

    public func setFrameConsumer(_ consumer: (any CameraFrameConsumer)?) {
        lock.withLock { $0.frameConsumer = consumer }
    }

    public func setEventHandler(_ handler: (@Sendable (CameraEvent) -> Void)?) {
        lock.withLock { $0.eventHandler = handler }
    }

    public func availableCameras() -> [CameraDeviceInfo] {
        Self.discoverAVDevices().map(CameraDeviceInfo.init(device:))
    }

    public func start(preferredCameraID: String?) async throws {
        let status = await permissionManager.requestAccess()
        switch status {
        case .authorized:
            break
        case .denied, .notDetermined:
            transitionState(.failed(.cameraPermissionDenied), emitError: .cameraPermissionDenied)
            throw PresenceError.cameraPermissionDenied
        case .restricted:
            transitionState(.failed(.cameraPermissionRestricted), emitError: .cameraPermissionRestricted)
            throw PresenceError.cameraPermissionRestricted
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: PresenceError.cameraUnavailable)
                    return
                }
                do {
                    try self.configureAndStartSessionOnQueue(preferredCameraID: preferredCameraID)
                    continuation.resume()
                } catch let error as PresenceError {
                    self.tearDownSessionOnQueue()
                    self.transitionState(.failed(error), emitError: error)
                    continuation.resume(throwing: error)
                } catch {
                    let mapped = PresenceError.cameraConfigurationFailed(error.localizedDescription)
                    self.tearDownSessionOnQueue()
                    self.transitionState(.failed(mapped), emitError: mapped)
                    continuation.resume(throwing: mapped)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.tearDownSessionOnQueue()
                self.transitionState(.stopped, emitError: nil)
                continuation.resume()
            }
        }
    }

    // MARK: - Session Queue Internals

    private func configureAndStartSessionOnQueue(preferredCameraID: String?) throws {
        tearDownSessionOnQueue()
        transitionState(.starting, emitError: nil)

        let avDevices = Self.discoverAVDevices()
        let deviceInfos = avDevices.map(CameraDeviceInfo.init(device:))

        guard let selectedInfo = CameraCaptureProfile.resolvePreferredDevice(
            from: deviceInfos,
            preferredID: preferredCameraID
        ) else {
            if preferredCameraID != nil && !deviceInfos.isEmpty {
                throw PresenceError.cameraDisconnected
            }
            throw PresenceError.cameraUnavailable
        }

        guard let selectedDevice = avDevices.first(where: { $0.uniqueID == selectedInfo.id }) else {
            throw PresenceError.cameraUnavailable
        }

        if selectedDevice.isInUseByAnotherApplication {
            throw PresenceError.cameraOccupiedByAnotherApp
        }

        let session = AVCaptureSession()
        session.beginConfiguration()

        applyEfficientPreset(to: session)

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: selectedDevice)
        } catch {
            session.commitConfiguration()
            throw mapAVError(error)
        }

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw PresenceError.cameraConfigurationFailed("Unable to attach camera input.")
        }
        session.addInput(input)

        configureLowFrameRateIfSupported(on: selectedDevice)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: profile.pixelFormat
        ]
        output.setSampleBufferDelegate(self, queue: outputQueue)

        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw PresenceError.cameraConfigurationFailed("Unable to attach video output.")
        }
        session.addOutput(output)

        session.commitConfiguration()

        self.captureSession = session
        self.videoOutput = output

        lock.withLock {
            $0.activeDeviceID = selectedInfo.id
            $0.requestedCameraID = preferredCameraID
            $0.hasDeliveredFirstFrame = false
        }

        installSessionObservers(for: session)
        scheduleInitializationTimeout(expectedSession: session)

        session.startRunning()

        if !session.isRunning {
            throw PresenceError.cameraConfigurationFailed("Capture session did not enter running state.")
        }

        transitionState(.running(selectedInfo), emitError: nil)
    }

    private func applyEfficientPreset(to session: AVCaptureSession) {
        let preferred = profile.presetPreference.avPreset
        if session.canSetSessionPreset(preferred) {
            session.sessionPreset = preferred
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        } else if session.canSetSessionPreset(.low) {
            session.sessionPreset = .low
        }
    }

    private func configureLowFrameRateIfSupported(on device: AVCaptureDevice) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard !ranges.isEmpty else { return }

        // Choose the lowest supported FPS that is >= targetFramesPerSecond, or the global minimum FPS.
        let targetFPS = profile.targetFramesPerSecond
        let chosenFPS: Double?
        if let matchingRange = ranges.first(where: { $0.minFrameRate <= targetFPS && targetFPS <= $0.maxFrameRate }) {
            chosenFPS = max(matchingRange.minFrameRate, min(targetFPS, matchingRange.maxFrameRate))
        } else {
            chosenFPS = ranges.map(\.minFrameRate).min()
        }

        guard let fps = chosenFPS, fps > 0 else { return }

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let duration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(fps.rounded()))))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        } catch {
            // Non-fatal: delegate-level monotonic throttling still bounds processing frequency.
        }
    }

    private func tearDownSessionOnQueue() {
        cancelInitializationTimeout()

        for token in sessionNotificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        sessionNotificationTokens.removeAll()

        if let output = videoOutput {
            output.setSampleBufferDelegate(nil, queue: nil)
        }

        if let session = captureSession {
            if session.isRunning {
                session.stopRunning()
            }
            session.beginConfiguration()
            for input in session.inputs {
                session.removeInput(input)
            }
            for output in session.outputs {
                session.removeOutput(output)
            }
            session.commitConfiguration()
        }

        captureSession = nil
        videoOutput = nil

        lock.withLock {
            $0.activeDeviceID = nil
            $0.hasDeliveredFirstFrame = false
        }
    }

    private func scheduleInitializationTimeout(expectedSession: AVCaptureSession) {
        cancelInitializationTimeout()
        let timeoutSeconds = profile.initializationTimeoutSeconds
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.captureSession === expectedSession else { return }
            let delivered = self.lock.withLock { $0.hasDeliveredFirstFrame }
            if !delivered {
                self.tearDownSessionOnQueue()
                self.transitionState(.failed(.cameraInitializationTimeout), emitError: .cameraInitializationTimeout)
            }
        }
        initTimeoutWorkItem = workItem
        sessionQueue.asyncAfter(deadline: .now() + timeoutSeconds, execute: workItem)
    }

    private func cancelInitializationTimeout() {
        initTimeoutWorkItem?.cancel()
        initTimeoutWorkItem = nil
    }

    // MARK: - Observers

    private func installDeviceLifecycleObservers() {
        guard !deviceObserversInstalled else { return }
        deviceObserversInstalled = true

        let center = NotificationCenter.default

        let connectedToken = center.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            let devices = self.availableCameras()
            self.emitEvent(.devicesChanged(devices))
        }

        let disconnectedToken = center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let disconnectedID = (notification.object as? AVCaptureDevice)?.uniqueID
            let devices = self.availableCameras()
            self.emitEvent(.devicesChanged(devices))

            let activeID = self.lock.withLock { $0.activeDeviceID }
            if let disconnectedID, disconnectedID == activeID {
                self.sessionQueue.async { [weak self] in
                    guard let self else { return }
                    self.tearDownSessionOnQueue()
                    self.transitionState(.failed(.cameraDisconnected), emitError: .cameraDisconnected)
                }
            }
        }

        deviceNotificationTokens.append(contentsOf: [connectedToken, disconnectedToken])
    }

    private func installSessionObservers(for session: AVCaptureSession) {
        let center = NotificationCenter.default

        let runtimeErrorToken = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let avError = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
            let mapped = avError.map { self.mapAVError($0) } ?? .cameraUnavailable
            self.sessionQueue.async { [weak self] in
                guard let self, self.captureSession === session else { return }
                self.tearDownSessionOnQueue()
                self.transitionState(.failed(mapped), emitError: mapped)
            }
        }

        let interruptedToken = center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.transitionState(
                .interrupted("Camera temporarily unavailable or in use by another application."),
                emitError: .cameraOccupiedByAnotherApp
            )
        }

        let interruptionEndedToken = center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.emitEvent(.interruptionEnded)
        }

        sessionNotificationTokens.append(contentsOf: [runtimeErrorToken, interruptedToken, interruptionEndedToken])
    }

    private func transitionState(_ newState: CameraSessionState, emitError: PresenceError?) {
        let handler = lock.withLock { state -> (@Sendable (CameraEvent) -> Void)? in
            state.state = newState
            return state.eventHandler
        }
        handler?(.stateChanged(newState))
        if let emitError {
            handler?(.errorOccurred(emitError))
        }
    }

    private func emitEvent(_ event: CameraEvent) {
        let handler = lock.withLock { $0.eventHandler }
        handler?(event)
    }

    private func mapAVError(_ error: Error) -> PresenceError {
        let nsError = error as NSError
        if nsError.domain == AVFoundationErrorDomain {
            switch AVError.Code(rawValue: nsError.code) {
            case .applicationIsNotAuthorizedToUseDevice:
                return .cameraPermissionDenied
            case .deviceNotConnected, .deviceWasDisconnected:
                return .cameraDisconnected
            case .deviceAlreadyUsedByAnotherSession:
                return .cameraOccupiedByAnotherApp
            default:
                return .cameraConfigurationFailed(nsError.localizedDescription)
            }
        }
        return .cameraConfigurationFailed(error.localizedDescription)
    }

    private static func discoverAVDevices() -> [AVCaptureDevice] {
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        return discoverySession.devices
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let (consumer, isFirstFrame) = lock.withLock { state -> ((any CameraFrameConsumer)?, Bool) in
            let first = !state.hasDeliveredFirstFrame
            state.hasDeliveredFirstFrame = true
            return (state.frameConsumer, first)
        }

        if isFirstFrame {
            sessionQueue.async { [weak self] in
                self?.cancelInitializationTimeout()
            }
        }

        guard let consumer else { return }

        let timestamp = clock.monotonicSeconds
        autoreleasepool {
            consumer.consumeFrame(pixelBuffer, monotonicTimestamp: timestamp)
        }
    }
}
