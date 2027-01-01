#!/usr/bin/env bash
set -euo pipefail

APP_NAME="DisplayPin"
BUNDLE_ID="com.sulhee.displaypin"
VERSION="1.0.1"
BUILD_NUMBER="12"
MIN_MACOS="14.0"
TEAM_ID="${TEAM_ID:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCES_DIR="${SCRIPT_DIR}/Sources"

choose_output_dir() {
  local candidates=()
  if [[ -n "${OUT_DIR:-}" ]]; then
    candidates+=("${OUT_DIR}")
  fi
  candidates+=("${HOME}/Desktop" "${HOME}/Downloads/${APP_NAME}" "${SCRIPT_DIR}/build")

  for dir in "${candidates[@]}"; do
    if mkdir -p "${dir}" 2>/dev/null; then
      local probe="${dir}/.displaypin_write_probe_$$"
      if touch "${probe}" 2>/dev/null; then
        rm -f "${probe}"
        echo "${dir}"
        return 0
      fi
    fi
  done

  echo "ERROR: Could not find a writable output directory." >&2
  return 1
}

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: DisplayPin must be built on macOS with Command Line Tools (swiftc)." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "ERROR: swiftc not found. Install Xcode Command Line Tools with: xcode-select --install" >&2
  exit 1
fi

DEST_DIR="$(choose_output_dir)"
FINAL_APP_BUNDLE="${DEST_DIR}/${APP_NAME}.app"

# Stage compile, codesign, verification, and notarization in /tmp to avoid
# File Provider xattrs (FinderInfo / fpfs) in ~/Documents or iCloud-synced folders.
STAGE_DIR="$(mktemp -d /tmp/displaypin_build.XXXXXX)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

APP_BUNDLE="${STAGE_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BINARY_PATH="${MACOS_DIR}/${APP_NAME}"

echo "==> Staging directory: ${STAGE_DIR}"
echo "==> Final output directory: ${DEST_DIR}"
echo "==> Building ${APP_NAME} v${VERSION} (build ${BUILD_NUMBER}, ${BUNDLE_ID})"

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

SWIFT_FILES=(
  "${SOURCES_DIR}/DisplaySignature.swift"
  "${SOURCES_DIR}/DisplayModels.swift"
  "${SOURCES_DIR}/L10n.swift"
  "${SOURCES_DIR}/Settings.swift"
  "${SOURCES_DIR}/SidecarNoticeStore.swift"
  "${SOURCES_DIR}/ProfileStore.swift"
  "${SOURCES_DIR}/DisplayManager.swift"
  "${SCRIPT_DIR}/PinSuiteEmbedded/Sources/PinSuiteEmbedded.swift"
  "${SOURCES_DIR}/AppDelegate.swift"
  "${SOURCES_DIR}/main.swift"
)

FRAMEWORKS=(
  -framework AppKit
  -framework CoreGraphics
  -framework ServiceManagement
  -framework Foundation
)

HOST_ARCH="$(uname -m)"
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  echo "==> Compiling universal binary (arm64 + x86_64)..."
  swiftc -O -swift-version 5 -target "arm64-apple-macos${MIN_MACOS}" \
    "${SWIFT_FILES[@]}" "${FRAMEWORKS[@]}" -o "${STAGE_DIR}/${APP_NAME}_arm64"
  swiftc -O -swift-version 5 -target "x86_64-apple-macos${MIN_MACOS}" \
    "${SWIFT_FILES[@]}" "${FRAMEWORKS[@]}" -o "${STAGE_DIR}/${APP_NAME}_x86_64"
  lipo -create "${STAGE_DIR}/${APP_NAME}_arm64" "${STAGE_DIR}/${APP_NAME}_x86_64" -output "${BINARY_PATH}"
else
  echo "==> Compiling for ${HOST_ARCH}-apple-macos${MIN_MACOS}..."
  swiftc -O -swift-version 5 -target "${HOST_ARCH}-apple-macos${MIN_MACOS}" \
    "${SWIFT_FILES[@]}" "${FRAMEWORKS[@]}" -o "${BINARY_PATH}"
fi
chmod 0755 "${BINARY_PATH}"

for lproj in en.lproj ko.lproj; do
  if [[ -d "${SCRIPT_DIR}/Resources/${lproj}" ]]; then
    cp -R "${SCRIPT_DIR}/Resources/${lproj}" "${RESOURCES_DIR}/${lproj}"
  else
    echo "ERROR: Missing localization resource directory: ${SCRIPT_DIR}/Resources/${lproj}" >&2
    exit 1
  fi
done

if [[ -f "${SCRIPT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
  cp "${SCRIPT_DIR}/Resources/MenuBarIcon.png" "${RESOURCES_DIR}/MenuBarIcon.png"
  cp "${SCRIPT_DIR}/Resources/MenuBarIcon@2x.png" "${RESOURCES_DIR}/MenuBarIcon@2x.png"
  cp "${SCRIPT_DIR}/PinSuiteEmbedded/Resources/"*.png "${RESOURCES_DIR}/"
else
  echo "ERROR: Missing app icon resource: ${SCRIPT_DIR}/Resources/AppIcon.icns" >&2
  exit 1
fi

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>ko</string>
    </array>
    <key>LSHasLocalizedDisplayName</key>
    <true/>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Sulhee. All rights reserved.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# Strip any extended attributes copied from File Provider / Downloads before signing.
if command -v xattr >/dev/null 2>&1; then
  xattr -cr "${APP_BUNDLE}" || true
fi

find_signing_identity() {
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "${SIGN_IDENTITY}"
    return 0
  fi

  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  local preferred
  preferred="$(echo "${identities}" | grep "Developer ID Application" | grep "(${TEAM_ID})" | head -n 1 | sed -n 's/.*"\(.*\)".*/\1/p' || true)"
  if [[ -n "${preferred}" ]]; then
    echo "${preferred}"
    return 0
  fi

  local any_dev_id
  any_dev_id="$(echo "${identities}" | grep "Developer ID Application" | head -n 1 | sed -n 's/.*"\(.*\)".*/\1/p' || true)"
  if [[ -n "${any_dev_id}" ]]; then
    echo "${any_dev_id}"
    return 0
  fi

  return 1
}

USED_DEVELOPER_ID=0
if IDENTITY="$(find_signing_identity)"; then
  echo "==> Signing with Developer ID: ${IDENTITY}"
  codesign --force --options runtime --timestamp --sign "${IDENTITY}" "${APP_BUNDLE}"
  USED_DEVELOPER_ID=1
else
  if [[ "${ALLOW_ADHOC:-0}" == "1" ]]; then
    echo "==> WARNING: No Developer ID Application identity found. Proceeding with ad-hoc signing (ALLOW_ADHOC=1)."
    codesign --force --sign - "${APP_BUNDLE}"
  else
    cat >&2 <<EOF
ERROR: No 'Developer ID Application' signing identity found (preferred Team ID: ${TEAM_ID}).
Install your Developer ID certificate in Keychain, or run a local test build with:
  ALLOW_ADHOC=1 ./build_app.command
EOF
    exit 1
  fi
fi

echo "==> Verifying code signature in staging directory..."
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
  echo "==> Skipping notarization (SKIP_NOTARIZE=1)."
elif [[ "${USED_DEVELOPER_ID}" == "1" ]]; then
  NOTARY_ZIP="${STAGE_DIR}/${APP_NAME}_notary.zip"

  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "==> Submitting for notarization using keychain profile '${NOTARY_PROFILE}'..."
    ditto -c -k --keepParent "${APP_BUNDLE}" "${NOTARY_ZIP}"
    xcrun notarytool submit "${NOTARY_ZIP}" --keychain-profile "${NOTARY_PROFILE}" --wait
    xcrun stapler staple "${APP_BUNDLE}"
    echo "==> Notarization and stapling completed."
  elif [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
    echo "==> Submitting for notarization using App Store Connect API key..."
    ditto -c -k --keepParent "${APP_BUNDLE}" "${NOTARY_ZIP}"
    xcrun notarytool submit "${NOTARY_ZIP}" \
      --key "${ASC_KEY_PATH}" \
      --key-id "${ASC_KEY_ID}" \
      --issuer "${ASC_ISSUER_ID}" \
      --wait
    xcrun stapler staple "${APP_BUNDLE}"
    echo "==> Notarization and stapling completed."
  else
    echo "==> No notarization credentials set (NOTARY_PROFILE or ASC_KEY_PATH/ASC_KEY_ID/ASC_ISSUER_ID). Skipping notarization."
  fi
fi

echo "==> Copying signed app bundle to ${FINAL_APP_BUNDLE}..."
rm -rf "${FINAL_APP_BUNDLE}"
ditto "${APP_BUNDLE}" "${FINAL_APP_BUNDLE}"

echo "==> Done: ${FINAL_APP_BUNDLE}"
