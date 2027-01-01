#!/bin/bash
# Rebuilds Artifacts/TinyASR.xcframework from the pinned upstream source. Needs Rust (https://rustup.rs) and Apple's
# Command Line Tools, but not Xcode. Downloads about 1 MB of source, without upstream's 2 GB of model files.
set -euo pipefail

revision=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
deployment=15.0
target=aarch64-apple-darwin

vendor=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PATH="$PATH:$HOME/.cargo/bin"
command -v cargo >/dev/null || { echo "Rust is missing. Install it from https://rustup.rs" >&2; exit 1; }

echo "Fetching tinyasr $revision"
git init -q "$work/tinyasr"
cd "$work/tinyasr"
git remote add origin https://github.com/dkaraush/tinyasr.git
git sparse-checkout set src include Cargo.toml LICENSE
git fetch -q --filter=blob:none --depth 1 origin "$revision"
git checkout -q FETCH_HEAD

patch="$vendor/BridgeSources/apple_sme2_accelerate.patch"
if [[ -f "$patch" ]]; then
  echo "Applying Apple SME2 + Accelerate patch"
  git apply "$patch"
fi

echo "Building for $target, macOS $deployment and later"
command -v rustup >/dev/null && rustup target add "$target" >/dev/null 2>&1
# Without the remapping, panic messages would carry the paths of the Mac this runs on.
MACOSX_DEPLOYMENT_TARGET=$deployment \
RUSTFLAGS="--remap-path-prefix=$work=/build --remap-path-prefix=$HOME=/home" \
  cargo build --quiet --release --features c-api --target "$target" --target-dir "$work/target"

# A Rust library also exports Rust's own symbols, and those of a second Rust library would collide with them. Joined into
# one object that shows only the C API, it is also eight times smaller.
library=$work/target/$target/release/libtinyasr.a
printf '_tinyasr_*\n_tinylid_*\n' > "$work/exports.txt"
ld -r -arch arm64 -platform_version macos "$deployment" "$deployment" -exported_symbols_list "$work/exports.txt" \
  -force_load "$library" -o "$work/tinyasr.o"
strip -x "$work/tinyasr.o"

# What `xcodebuild -create-xcframework` would write.
framework=$work/TinyASR.xcframework
mkdir -p "$framework/macos-arm64/Headers"
libtool -static -o "$framework/macos-arm64/libtinyasr.a" "$work/tinyasr.o"
cp include/tinyasr.h include/tinylid.h "$framework/macos-arm64/Headers/"
cat > "$framework/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key>
			<string>libtinyasr.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>macos-arm64</string>
			<key>LibraryPath</key>
			<string>libtinyasr.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>macos</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
PLIST
plutil -lint -s "$framework/Info.plist"
for name in tinyasr_file_new tinylid_predict_parallel; do
  nm -gU "$framework/macos-arm64/libtinyasr.a" 2>/dev/null | grep -q " _$name\$" || { echo "$name is missing from the library." >&2; exit 1; }
done
if strings "$framework/macos-arm64/libtinyasr.a" | grep -E '/Users/|/var/folders/'; then
  echo "The library contains paths of this Mac." >&2
  exit 1
fi

cp LICENSE "$vendor/Notices/TINYASR-LICENSE"
rm -rf "$vendor/Artifacts/TinyASR.xcframework"
mv "$framework" "$vendor/Artifacts/"
echo "Done: $(du -h "$vendor/Artifacts/TinyASR.xcframework/macos-arm64/libtinyasr.a" | cut -f1) arm64"
