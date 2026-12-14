#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

PRODUCT_NAME="ObfuscatorWorkbenchApp"
APP_NAME="ObfuscatorWorkbench"
BUILD_ROOT="${OBF_BUILD_ROOT:-${REPO_ROOT}/build}"
mkdir -p "${BUILD_ROOT}"
FINAL_BUNDLE="${BUILD_ROOT}/${APP_NAME}.app"
STAGE="$(mktemp -d "${BUILD_ROOT}/.assembly.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP_BUNDLE="${STAGE}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "[1/5] Building ${PRODUCT_NAME} (release, arm64)..."
JS_DIR="${REPO_ROOT}/Resources/ThirdParty/JavaScriptObfuscator"
JS_HASH="$(sed -n 's/.*static let sha256 = "\([0-9a-f]*\)".*/\1/p' Sources/LanguageEngines/ScriptComponent.swift)"
if [[ -z "$JS_HASH" || ! -s "$JS_DIR/LICENSE.txt" || ! -s "$JS_DIR/THIRD_PARTY_NOTICES.txt" ]] ||
   ! (cd "$JS_DIR" && printf '%s  index.browser.js\n' "$JS_HASH" | /usr/bin/shasum -a 256 -c -); then
    echo "error: bundled JavaScript component or license files are missing or invalid" >&2
    exit 1
fi
BUILD_FLAGS=(-c release --arch arm64 -debug-info-format none)
if [[ -n "${OBF_SWIFT_SCRATCH:-}" ]]; then
    BUILD_FLAGS+=(--scratch-path "$OBF_SWIFT_SCRATCH")
fi
swift build "${BUILD_FLAGS[@]}" --product "${PRODUCT_NAME}" \
    -Xswiftc -file-prefix-map -Xswiftc "${REPO_ROOT}=."

BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${PRODUCT_NAME}"

if [[ ! -f "${BIN_PATH}" ]]; then
    echo "error: built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "[2/5] Assembling ${APP_BUNDLE}..."
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${PRODUCT_NAME}"
chmod +x "${MACOS_DIR}/${PRODUCT_NAME}"
# The packaged binary does not need the linker's absolute paths to object files.
xcrun strip -S "${MACOS_DIR}/${PRODUCT_NAME}"
if LC_ALL=C grep -aFq -e "${REPO_ROOT}/" -e "${HOME}/" "${MACOS_DIR}/${PRODUCT_NAME}"; then
    echo "error: a local path is still embedded in the packaged executable" >&2
    exit 1
fi

echo "[3/5] Writing Contents/Info.plist..."
cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
        <string>zh-Hant</string>
        <string>ja</string>
        <string>ko</string>
        <string>de</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>ObfuscatorWorkbench</string>
    <key>CFBundleExecutable</key>
    <string>ObfuscatorWorkbenchApp</string>
    <key>CFBundleIconFile</key>
    <string>ObfuscatorWorkbench</string>
    <key>CFBundleIdentifier</key>
    <string>com.obfuscator.workbench</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>ObfuscatorWorkbench</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "[4/5] Copying AppIcon and Resources/ into ${RESOURCES_DIR}..."
ICNS_SRC="${REPO_ROOT}/Resources/AppIcon/ObfuscatorWorkbench.icns"
if [[ ! -f "${ICNS_SRC}" ]]; then
    echo "error: AppIcon not found at ${ICNS_SRC}" >&2
    exit 1
fi
cp "${ICNS_SRC}" "${RESOURCES_DIR}/ObfuscatorWorkbench.icns"

if [[ ! -d "${REPO_ROOT}/Resources" ]]; then
    echo "error: Resources/ directory not found at ${REPO_ROOT}/Resources" >&2
    exit 1
fi
/usr/bin/rsync -a --exclude='.DS_Store' --exclude='._*' "${REPO_ROOT}/Resources/" "${RESOURCES_DIR}/Resources/"
cp "${REPO_ROOT}/LICENSE" "${REPO_ROOT}/THIRD_PARTY_NOTICES.md" "${RESOURCES_DIR}/"

echo "[4b/5] Generating .lproj localization bundles (en, zh-Hans, zh-Hant, ja, ko, de)..."
write_lproj() {
    local code="$1"
    local display_name="$2"
    local dir="${RESOURCES_DIR}/${code}.lproj"
    mkdir -p "${dir}"
    cat > "${dir}/InfoPlist.strings" << STRINGS
"CFBundleDisplayName" = "${display_name}";
"CFBundleName" = "${display_name}";
STRINGS
    cat > "${dir}/Localizable.strings" << STRINGS
"app.title" = "${display_name}";
STRINGS
}

write_lproj "en" "ObfuscatorWorkbench"
write_lproj "zh-Hans" "iOS 混淆与验包工作台"
write_lproj "zh-Hant" "iOS 混淆與驗包工作台"
write_lproj "ja" "ObfuscatorWorkbench"
write_lproj "ko" "ObfuscatorWorkbench"
write_lproj "de" "ObfuscatorWorkbench"

echo "[5/5] Signing and verifying ${APP_BUNDLE}..."
xattr -cr "${APP_BUNDLE}" 2>/dev/null || true
/usr/bin/codesign -s - --force --deep "${APP_BUNDLE}"
/usr/bin/codesign --verify --deep --strict "${APP_BUNDLE}"

echo "Verification details:"
/usr/bin/file "${MACOS_DIR}/${PRODUCT_NAME}"
/usr/bin/codesign -dvv "${APP_BUNDLE}" 2>&1 | grep -E "Identifier=|Format=|Signature=|Authority=|TeamIdentifier=" || true
# Replace only after the entire new bundle passes verification.
if [[ -e "$FINAL_BUNDLE" || -L "$FINAL_BUNDLE" ]]; then
    if [[ -L "$FINAL_BUNDLE" || ! -f "$FINAL_BUNDLE/Contents/MacOS/$PRODUCT_NAME" ]]; then
        echo "error: refusing to replace an unrelated path at $FINAL_BUNDLE" >&2
        exit 1
    fi
    mv "$FINAL_BUNDLE" "$STAGE/previous.app"
fi
if ! mv "$APP_BUNDLE" "$FINAL_BUNDLE"; then
    if [[ -d "$STAGE/previous.app" ]]; then
        trap - EXIT
        mv "$STAGE/previous.app" "$FINAL_BUNDLE" || echo "Previous build saved in $STAGE" >&2
    fi
    exit 1
fi
echo "Successfully built ${FINAL_BUNDLE}"
