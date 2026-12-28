#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PKG_DIR="${ROOT_DIR}/LocalImageMac"
APP_NAME="LocalImage"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"

echo "[1/4] SwiftUI 릴리즈 빌드 중..."
swift build ${SWIFT_BUILD_FLAGS:-} --package-path "$PKG_DIR" -c release

BIN_PATH="$(swift build ${SWIFT_BUILD_FLAGS:-} --package-path "$PKG_DIR" -c release --show-bin-path)/LocalImageMac"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "[오류] 빌드 바이너리를 찾지 못했습니다: $BIN_PATH" >&2
  exit 1
fi

echo "[2/4] macOS .app 번들 패키징 중..."
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "$BIN_PATH" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/spec/models.catalog.json" "${APP_BUNDLE}/Contents/Resources/models.catalog.json"

echo "[3/4] macOS 네이티브 앱 아이콘(AppIcon.icns) 생성 중..."
swift "${ROOT_DIR}/scripts/generate-icon.swift" "${APP_BUNDLE}/Contents/Resources"

cat > "${APP_BUNDLE}/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>ko</string>
  <key>CFBundleExecutable</key>
  <string>LocalImage</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.localimage.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>LocalImage</string>
  <key>CFBundleDisplayName</key>
  <string>LocalImage</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
EOF

touch "$APP_BUNDLE"

echo "[4/4] 완료: $APP_BUNDLE"
du -sh "$APP_BUNDLE"
echo "응용 프로그램 폴더 바로가기 연결 예: ln -sfn \"$APP_BUNDLE\" /Applications/${APP_NAME}.app"
