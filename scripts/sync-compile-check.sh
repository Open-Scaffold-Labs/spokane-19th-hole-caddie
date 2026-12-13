#!/usr/bin/env bash
# Builds the iOS app's Sync folder on Linux (or macOS) and runs its tests, because the full app target needs Xcode.
# It makes a throwaway SwiftPM package whose only target is the real files in App/Spokane19thHoleCaddie/Sync, linked
# against SpokaneGolfCore, plus App/Spokane19thHoleCaddieTests/SpokaneSyncTests.swift. URLSession comes from
# FoundationNetworking on Linux. Needs a Swift 6 toolchain on PATH.
# Usage: scripts/sync-compile-check.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Sources/Spokane19thHoleCaddie" "$TMP/Tests/Spokane19thHoleCaddieTests"
for f in "$ROOT"/App/Spokane19thHoleCaddie/Sync/*.swift; do ln -s "$f" "$TMP/Sources/Spokane19thHoleCaddie/$(basename "$f")"; done
ln -s "$ROOT/App/Spokane19thHoleCaddieTests/SpokaneSyncTests.swift" "$TMP/Tests/Spokane19thHoleCaddieTests/SpokaneSyncTests.swift"
cat >"$TMP/Package.swift" <<PKG
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SyncCompileCheck",
    platforms: [.iOS(.v18), .macOS(.v15)],
    dependencies: [.package(path: "$ROOT/Packages/SpokaneGolfCore")],
    targets: [
        .target(name: "Spokane19thHoleCaddie", dependencies: [.product(name: "SpokaneGolfCore", package: "SpokaneGolfCore")]),
        .testTarget(name: "Spokane19thHoleCaddieTests", dependencies: ["Spokane19thHoleCaddie"]),
    ]
)
PKG
cd "$TMP"
swift test 2>&1 | tee "$TMP/out.log" | grep -vE "^\[[0-9]+/[0-9]+\]|^Test Case .* (started|passed)" || true
grep -E "Executed [0-9]+ tests, with 0 failures" "$TMP/out.log" | tail -n 1
if grep -qE "error:|with [1-9][0-9]* failures" "$TMP/out.log"; then echo "sync-compile-check: FAILED"; exit 1; fi
echo "sync-compile-check: ok"
