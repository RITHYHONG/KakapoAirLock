SDK_PATH := $(shell xcrun -sdk macosx --show-sdk-path)
MODULE_CACHE := $(CURDIR)/.build/module-cache
SWIFTPM_FLAGS := --disable-sandbox --cache-path .build/swiftpm-cache --config-path .build/swiftpm-config --security-path .build/swiftpm-security -Xswiftc -module-cache-path -Xswiftc "$(MODULE_CACHE)"

.PHONY: build test test-unit app app-debug install benchmark release clean

prep-cache:
	@mkdir -p .build/module-cache .build/swiftpm-cache .build/swiftpm-config .build/swiftpm-security

build: prep-cache
	CLANG_MODULE_CACHE_PATH="$(MODULE_CACHE)" SWIFT_MODULECACHE_PATH="$(MODULE_CACHE)" SDKROOT="$(SDK_PATH)" swift build $(SWIFTPM_FLAGS)

test: prep-cache
	CLANG_MODULE_CACHE_PATH="$(MODULE_CACHE)" SWIFT_MODULECACHE_PATH="$(MODULE_CACHE)" SDKROOT="$(SDK_PATH)" swift test $(SWIFTPM_FLAGS)

test-unit: prep-cache
	CLANG_MODULE_CACHE_PATH="$(MODULE_CACHE)" SWIFT_MODULECACHE_PATH="$(MODULE_CACHE)" SDKROOT="$(SDK_PATH)" swift test $(SWIFTPM_FLAGS) --filter "PresenceGuardUnitTests|PresenceGuardStateMachineTests"

app:
	./scripts/build-app.sh release

app-debug:
	./scripts/build-app.sh debug

install:
	./scripts/install-app.sh

benchmark:
	./scripts/benchmark.sh

release:
	./scripts/package-release.sh

clean:
	rm -rf .build build dist
