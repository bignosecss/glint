#!/usr/bin/env bash
# Compile and run the Mac app's property tests.
#
# `swift test` needs XCTest from Xcode; this repo builds with Command Line
# Tools alone, so the harness is a plain executable and the pure source files
# are compiled into it directly. No dependency is added.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[[ "$(uname -s)" == "Darwin" ]] || { echo "test-swift needs macOS" >&2; exit 1; }
command -v swiftc >/dev/null 2>&1 || { echo "test-swift needs swiftc" >&2; exit 1; }

mkdir -p build
swiftc -O -o build/glint-property-tests \
    mac/Sources/Glint/Core/Models.swift \
    mac/Sources/Glint/Core/Log.swift \
    mac/Sources/Glint/Core/Settings.swift \
    mac/Sources/Glint/Core/Speech.swift \
    mac/Sources/Glint/Core/APIClient.swift \
    mac/Sources/Glint/Core/PanelGeometry.swift \
    mac/Sources/Glint/Core/PanelDrag.swift \
    mac/Sources/Glint/UI/PanelHeightState.swift \
    mac/Sources/Glint/Selection/HotKey.swift \
    mac/Sources/Glint/Selection/SelectionRetry.swift \
    mac/Sources/Glint/Selection/SelectionReadPolicy.swift \
    mac/Sources/Glint/Selection/SecureFieldRule.swift \
    mac/Tests/PropertyTests/main.swift
./build/glint-property-tests
