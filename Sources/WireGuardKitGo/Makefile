# SPDX-License-Identifier: MIT
# Xcode supplies platform, architecture, deployment target and output directory.
export PATH := $(PATH):/usr/local/bin:/opt/homebrew/bin

.PHONY: build install version-header clean test test-network
build install version-header clean test test-network:
	@python3 ../../scripts/go-bridge/build.py $@
