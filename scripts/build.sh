#!/bin/bash
# Builds build/Talkspun.app from source. Needs only Apple's Command Line Tools (xcode-select --install).
#
#   scripts/build.sh              build the app
#   scripts/build.sh --install    build it, then put it in ~/Applications and open it
#
# TALKSPUN_SIGN="<identity>" signs with your own certificate. macOS ties the microphone and typing
# permissions to the signature, so with the default ad-hoc signature you grant them again after a rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

name=Talkspun
version=$(cat VERSION)
sign=${TALKSPUN_SIGN:--}

[[ $(uname -m) == arm64 ]] || { echo "Talkspun needs a Mac with Apple silicon." >&2; exit 1; }
[[ $(sw_vers -productVersion | cut -d. -f1) -ge 15 ]] || { echo "Talkspun needs macOS 15 or later." >&2; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "Install the Command Line Tools first: xcode-select --install" >&2; exit 1; }

scripts/check_network.sh
swift build -c release --product "$name"
products=$(swift build -c release --show-bin-path)

app=build/$name.app
rm -rf "build/stage"
mkdir -p "build/stage/$name.app/Contents/MacOS" "build/stage/$name.app/Contents/Resources"
stage=build/stage/$name.app/Contents

cp "$products/$name" "$stage/MacOS/$name"
strip -x "$stage/MacOS/$name"
for bundle in "$products"/*.bundle; do
  [[ -e $bundle ]] && cp -R "$bundle" "$stage/Resources/"
done
cp packaging/AppIcon.icns "$stage/Resources/AppIcon.icns"
cp LICENSE NOTICE.md "$stage/Resources/"
# The licences of what is inside ask to travel with it.
mkdir "$stage/Resources/Licenses"
cp -R Vendor/TinyASR/Notices "$stage/Resources/Licenses/TinyASR"
cp Vendor/BloodUI/LICENSE "$stage/Resources/Licenses/BloodUI.txt"
sed "s/@VERSION@/$version/g" packaging/Info.plist > "$stage/Info.plist"
plutil -lint -s "$stage/Info.plist"

options=(--force --sign "$sign" --entitlements packaging/Talkspun.entitlements)
# A real certificate also gets the hardened runtime, which notarization asks for.
[[ $sign != - ]] && options+=(--options runtime --timestamp=none)
codesign "${options[@]}" "build/stage/$name.app"
codesign --verify --strict "build/stage/$name.app"

rm -rf "$app"
mv "build/stage/$name.app" "$app"
rmdir build/stage
echo "Built $app ($(du -sh "$app" | cut -f1 | tr -d ' '))"

if [[ ${1:-} == --install ]]; then
  target="$HOME/Applications/$name.app"
  mkdir -p "$HOME/Applications"
  if pgrep -xq "$name"; then
    echo "Quit Talkspun first, then run this again." >&2
    exit 1
  fi
  if [[ -e $target ]]; then
    old=$(mktemp -d "${TMPDIR:-/tmp}/talkspun-old.XXXXXX")
    mv "$target" "$old/"
    echo "The previous version is in $old"
  fi
  cp -R "$app" "$target"
  open "$target"
  echo "Installed $target"
fi
