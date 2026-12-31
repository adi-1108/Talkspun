#!/bin/bash
# Builds into bench/runs/bin: talkspun-cli, and small workers that keep Talkspun, whisper.cpp and Apple's transcriber loaded.
# Needs the Command Line Tools (or Xcode) and `brew install whisper-cpp`.
set -euo pipefail
cd "$(dirname "$0")/../.."
bin=bench/runs/bin
products=.build/bench/release
swift build -c release --scratch-path .build/bench --product talkspun-cli
rm -rf "$bin/new" && mkdir -p "$bin/new"
cp -R "$products/talkspun-cli" "$products/Talkspun_TalkspunCore.bundle" "$bin/new/"

# The worker links the very objects that talkspun-cli was built from.
library=Vendor/TinyASR/Artifacts/TinyASR.xcframework/macos-arm64
echo "module TinyASRBridge { umbrella header \"$PWD/Vendor/TinyASR/Sources/TinyASRBridge/include/TinyASRBridge.h\" export * }" > "$bin/new/module.modulemap"
swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 -parse-as-library bench/speech/workers/talkspun.swift -I "$products" \
  -Xcc -I"$library/Headers" -Xcc -fmodule-map-file="$bin/new/module.modulemap" \
  -Xcc -fmodule-map-file=Sources/TalkspunStudent/include/module.modulemap \
  "$products"/{TalkspunCore,TalkspunModel,TalkspunStudent,TinyASRBridge}.o "$library/libtinyasr.a" \
  -lsqlite3 -lz -lc++ -framework Accelerate -o "$bin/new/talkspun"

swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 -parse-as-library bench/speech/workers/apple.swift -o "$bin/new/apple"
brew=$(brew --prefix)
clang++ -std=c++20 -O2 -DNDEBUG bench/speech/workers/whisper.cpp -I"$brew/include" -L"$brew/lib" -lwhisper -lggml -lggml-base -o "$bin/new/whisper"

# Moved into place, so a worker that is still running keeps its own copy.
rm -rf "$bin/Talkspun_TalkspunCore.bundle" "$bin/new/module.modulemap"
mv "$bin"/new/* "$bin/"
rmdir "$bin/new"
