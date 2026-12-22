#!/usr/bin/env bash
# Builds dist/renamer.app: a universal (Apple Silicon + Intel) release build, ad-hoc signed.
# Usage: scripts/build-app.sh [--native]   (--native: this Mac's architecture only, faster)
set -euo pipefail

cd "$(dirname "$0")/.."
version="$(tr -d '[:space:]' < VERSION)"
app="dist/renamer.app"

if [[ "${1:-}" == "--native" ]]; then
    arch_flags=()
else
    arch_flags=(--arch arm64 --arch x86_64)
fi

swift build -c release "${arch_flags[@]+"${arch_flags[@]}"}"
bin_dir="$(swift build -c release "${arch_flags[@]+"${arch_flags[@]}"}" --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/Renamer" "$app/Contents/MacOS/Renamer"
# SwiftUI looks up Text("…") strings in the main bundle, so the compiled String Catalog (.lproj
# folders in SwiftPM's resource bundle) goes into Contents/Resources directly.
shopt -s nullglob
for lproj in "$bin_dir"/Renamer_Renamer.bundle/Contents/Resources/*.lproj "$bin_dir"/Renamer_Renamer.bundle/*.lproj; do
    cp -R "$lproj" "$app/Contents/Resources/"
done
shopt -u nullglob
sed "s/__VERSION__/$version/g" Resources/Info.plist.template > "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign --force --sign - --options runtime --timestamp=none "$app"
echo "Built $app (version $version, $(lipo -archs "$app/Contents/MacOS/Renamer"))"
