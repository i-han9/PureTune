#!/usr/bin/env bash
set -euo pipefail

# PureTune macOS 原生 .app 应用包与可选 .dmg 镜像构建脚本
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPM_DIR="${ROOT_DIR}/PureTuneMac"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="PureTune"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
ARCH="$(uname -m)"
BUILD_CONFIG="release"
BUILD_DMG=0

cleanup_tmp() {
  if [[ -n "${ICON_TMP_ROOT:-}" && -d "${ICON_TMP_ROOT}" ]]; then
    rm -rf "${ICON_TMP_ROOT}"
  fi
}
trap cleanup_tmp EXIT

trash_or_remove() {
  local target="$1"
  local base_name
  base_name="$(basename "${target}")"
  if [[ -e "${target}" ]]; then
    if [[ -d "${HOME}/.Trash" && -w "${HOME}/.Trash" ]]; then
      mv "${target}" "${HOME}/.Trash/${base_name}-$(date +%s)-$$"
    else
      rm -rf "${target}"
    fi
  fi
}

for arg in "$@"; do
  case "$arg" in
    --debug) BUILD_CONFIG="debug" ;;
    --release) BUILD_CONFIG="release" ;;
    --dmg) BUILD_DMG=1 ;;
  esac
done

echo "==> [1/4] 编译 PureTuneMac (${BUILD_CONFIG})..."
cd "${SPM_DIR}"
swift build -c "${BUILD_CONFIG}"
BIN_DIR="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)"

echo "==> [2/4] 生成 Retina 多尺寸 AppIcon.icns..."
mkdir -p "${DIST_DIR}"
ICON_SRC="${SPM_DIR}/Sources/PureTuneApp/Resources/app_icon.png"
ICON_TMP_ROOT="$(mktemp -d)"
ICONSET_DIR="${ICON_TMP_ROOT}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

if [[ -f "${ICON_SRC}" ]]; then
  for sz in 16 32 128 256 512; do
    sz2=$((sz * 2))
    sips -z "${sz}" "${sz}" "${ICON_SRC}" --out "${ICONSET_DIR}/icon_${sz}x${sz}.png" >/dev/null
    sips -z "${sz2}" "${sz2}" "${ICON_SRC}" --out "${ICONSET_DIR}/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "${ICONSET_DIR}" -o "${DIST_DIR}/AppIcon.icns" 2>/dev/null || true
fi

echo "==> [3/4] 组装标准 macOS 应用程序包 ${APP_BUNDLE}..."
trash_or_remove "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

if [[ -f "${DIST_DIR}/AppIcon.icns" ]]; then
  mv "${DIST_DIR}/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

# 拷贝 SwiftPM 资源 Bundle（图标等）到标准 Contents/Resources 目录（避免污染 .app 根目录导致 codesign 报错）
for bundle in "${BIN_DIR}"/*.bundle; do
  if [[ -d "${bundle}" ]]; then
    cp -R "${bundle}" "${APP_BUNDLE}/Contents/Resources/"
  fi
done

cat > "${APP_BUNDLE}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>PureTune</string>
    <key>CFBundleExecutable</key>
    <string>PureTune</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ihan9.puretune.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PureTune</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "==> [4/4] 执行本地 Ad-hoc 代码签名..."
codesign --force --deep --sign - "${APP_BUNDLE}"
echo "构建完成: ${APP_BUNDLE}"

if [[ "${BUILD_DMG}" -eq 1 ]]; then
  DMG_PATH="${DIST_DIR}/PureTune-macOS-${ARCH}.dmg"
  trash_or_remove "${DMG_PATH}"
  hdiutil create -volname "PureTune" -srcfolder "${APP_BUNDLE}" -ov -format UDZO "${DMG_PATH}" >/dev/null
  echo "DMG 镜像已生成: ${DMG_PATH}"
fi
