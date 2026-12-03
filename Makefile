# SPDX-License-Identifier: MIT
PROFILE ?= modern
SIGNING ?= auto
export GOTOOLCHAIN := local
.PHONY: preflight lint test-lint build build-modern build-legacy build-legacy-preview build-preview build-ios build-simulator test test-portable test-network test-upstream release
preflight:
	scripts/preflight.sh
lint:
	python3 scripts/lint/check.py
test-lint:
	python3 Tests/Lint/test_checks.py
build:
	python3 scripts/apple_build.py $(PROFILE) --signing $(SIGNING)
build-modern build-legacy build-legacy-preview build-preview build-ios build-simulator:
	python3 scripts/apple_build.py $(@:build-%=%) --signing $(SIGNING)
.PHONY: build-device-preview install-device-preview
build-device-preview:
	python3 scripts/device-preview.py build
install-device-preview:
	python3 scripts/device-preview.py install $(if $(filter 1,$(PROVISION)),--provision)
test-portable:
	python3 -m unittest discover -s Tests/BuildTools -p 'test_*.py'
test: test-portable
	scripts/test-keys.sh
	scripts/test-dns.sh
	scripts/test-storage.sh
	scripts/test-archives.sh
	scripts/test-log.sh
	scripts/test-updates.sh
	$(MAKE) -C Sources/WireGuardKitGo test WG_PROFILE=$(if $(filter legacy legacy-preview,$(PROFILE)),legacy,modern)
test-upstream:
	python3 scripts/go-bridge/build.py test-upstream
test-network:
	$(MAKE) -C Sources/WireGuardKitGo test-network
release: lint test
	python3 scripts/apple_build.py $(PROFILE) --signing required --release

.PHONY: verify-update-tag
verify-update-tag:
	python3 scripts/check-release-tag.py "$(RELEASE_TAG)"

.PHONY: test-ui test-extended
test-ui: build-preview build-simulator
	scripts/test-interface.sh macos
	python3 scripts/test-simulators.py
test-extended: test test-ui test-network
