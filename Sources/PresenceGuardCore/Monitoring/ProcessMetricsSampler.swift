import Darwin
import Foundation

/// On-demand process memory footprint sampler backed by Mach `TASK_VM_INFO`.
/// Designed strictly for pull-based inspection (Diagnostics view & benchmarks) with zero background polling.
public enum ProcessMetricsSampler {
    /// Returns the current process physical memory footprint (`phys_footprint`) in MiB.
    public static func currentPhysicalFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }
}
