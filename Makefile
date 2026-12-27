.DEFAULT_GOAL := local-build

APP = Therm
BUNDLE_ID = com.kidusshun.Therm
LOCAL_DERIVED_DATA ?= $(CURDIR)/build/therm
# Built for Apple Silicon on any Mac, because GitHub's Intel machines are the ones that are free.
LOCAL_XCODE_ARGS = -project Stats.xcodeproj -scheme Therm -configuration Debug -destination 'generic/platform=macOS' ARCHS=arm64 -derivedDataPath "$(LOCAL_DERIVED_DATA)" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=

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

SWIFTLINT_VERSION = 0.65.1

lint:
	@test "$$(swiftlint version)" = "$(SWIFTLINT_VERSION)" || echo "warning: CI uses SwiftLint $(SWIFTLINT_VERSION), this is $$(swiftlint version)"
	swiftlint lint --quiet

i18n:
	python3 Kit/scripts/i18n.py

# Everything GitHub Actions runs. Run this before every commit.
check: lint i18n test-monitoring test-smc local-check
	@echo "All local checks passed."

# Shows the real panel on screen for about a minute, without taking focus.
acceptance:
	swift run ThermAcceptance "build/acceptance/$$(date +%F)"

# CPU and memory in each state, over about five minutes. Best with other heavy apps closed.
measure:
	swift run -c release -Xswiftc -enable-testing ThermAcceptance "build/acceptance/measure-$$(date +%F)" --measure

# A Release app for this Mac in build/package. "-" signs it for local use only; pass SIGN_IDENTITY to use a certificate.
SIGN_IDENTITY ?= -
PACKAGE = $(CURDIR)/build/package/Therm.app

package:
	xcodebuild -project Stats.xcodeproj -scheme Therm -configuration Release -destination 'platform=macOS,arch=arm64' ARCHS=arm64 -derivedDataPath "$(LOCAL_DERIVED_DATA)" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= SWIFT_OPTIMIZATION_LEVEL=-Osize build
	python3 Kit/scripts/check-therm-build.py "$(LOCAL_DERIVED_DATA)/Build/Products/Release/Therm.app"
	mkdir -p "$(CURDIR)/build/package"
	rsync -a --delete "$(LOCAL_DERIVED_DATA)/Build/Products/Release/Therm.app/" "$(PACKAGE)/"
	# The check above needs the names in the binary. The finished app does not.
	strip -rSTx "$(PACKAGE)/Contents/MacOS/Therm"
	codesign --force --sign "$(SIGN_IDENTITY)" --options runtime "$(PACKAGE)"
	codesign --verify --strict "$(PACKAGE)"
	python3 Kit/scripts/check-therm-build.py "$(PACKAGE)"

.PHONY: lint i18n check acceptance measure package
