#!/usr/bin/env bash
# Create a local, ad hoc signed preview. No signing credentials or publishing steps.
set -euo pipefail
cd "$(dirname "$0")/.."
export OBF_BUILD_ROOT="${OBF_BUILD_ROOT:-$PWD/build}"
bash Scripts/build_app.sh

app="$OBF_BUILD_ROOT/ObfuscatorWorkbench.app"
plist="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$plist")"
build="$(plutil -extract CFBundleVersion raw -o - "$plist")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ && "$build" =~ ^[0-9]+$ ]]
archive="ObfuscatorWorkbench-${version}-build${build}-macOS-arm64-adhoc.zip"

mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.preview.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
/usr/bin/ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/$archive"
/usr/bin/ditto -x -k "$stage/$archive" "$stage/unpacked"
unpacked="$stage/unpacked/ObfuscatorWorkbench.app"
/usr/bin/codesign --verify --deep --strict "$unpacked"
/usr/bin/python3 Scripts/check_distribution.py --app "$unpacked"
diff -qr "$app" "$unpacked"
(
    cd "$stage"
    /usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
    /usr/bin/shasum -a 256 -c "$archive.sha256"
)
mv "$stage/$archive" "$stage/$archive.sha256" dist/
echo "Local preview only. No Developer ID signature or notarization."
echo "$PWD/dist/$archive"
