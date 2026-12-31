#!/bin/sh
# Inserts text into a window of its own and uses the real shortcut listener. Run it after changing either of them:
#
#   Tests/Support/insertion-check.sh
#
# It takes the keyboard focus for a few seconds, waits for a quiet moment first, and is skipped when the terminal has no
# permission to type in other apps. It is no `swift test`, because AppKit ends the test runner's event loop.
set -e
cd "$(dirname "$0")/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
common="-swift-version 5 -target $(uname -m)-apple-macos15.0"
swiftc $common -parse-as-library -module-name TalkspunModel -emit-module -emit-module-path "$build/TalkspunModel.swiftmodule" \
    -emit-library -static -o "$build/libTalkspunModel.a" Sources/TalkspunModel/*.swift
swiftc $common -parse-as-library -module-name InsertionCheck -I "$build" -L "$build" -lTalkspunModel -o "$build/check" \
    Sources/TalkspunCore/System/*.swift Tests/Support/insertion-check.swift
"$build/check"
