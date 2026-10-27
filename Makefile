.DEFAULT_GOAL := local-build

APP = Therm
BUNDLE_ID = com.kidusshun.Therm
LOCAL_DERIVED_DATA ?= $(CURDIR)/build/local
LOCAL_XCODE_ARGS = -project Stats.xcodeproj -scheme Therm -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$(LOCAL_DERIVED_DATA)" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=

# Local targets compile and inspect artifacts; they never launch or install the app.
build: local-build

local-build:
	xcodebuild $(LOCAL_XCODE_ARGS) build

local-check: local-build
	python3 Kit/scripts/check-therm-build.py "$(LOCAL_DERIVED_DATA)/Build/Products/Debug/Therm.app"

local-build-for-testing:
	xcodebuild $(LOCAL_XCODE_ARGS) build-for-testing

test-smc:
	python3 Kit/scripts/run-smc-tests.py

.PHONY: build local-build local-check local-build-for-testing test-smc

test-local-network:
	python3 Kit/scripts/test-local-network.py

.PHONY: test-local-network

probe-sensors:
	python3 Kit/scripts/probe-sensors.py --context "$${THERM_PROBE_CONTEXT:-unspecified}"

.PHONY: probe-sensors

test-thermal-models:
	python3 Kit/scripts/test-thermal-models.py "$(LOCAL_DERIVED_DATA)/Build/Products/Debug"

.PHONY: test-thermal-models

test-monitoring:
	swift test

.PHONY: test-monitoring
