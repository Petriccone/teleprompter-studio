#!/bin/zsh
# Builds Teleprompter Studio and installs it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="build/Teleprompter Studio.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/TeleprompterStudio "$APP/Contents/MacOS/TeleprompterStudio"
cp tools/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Teleprompter Studio</string>
  <key>CFBundleDisplayName</key><string>Teleprompter Studio</string>
  <key>CFBundleIdentifier</key><string>local.craft.teleprompter-studio</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleExecutable</key><string>TeleprompterStudio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.video</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCameraUsageDescription</key><string>A câmera é usada para gravar você lendo o roteiro.</string>
  <key>NSMicrophoneUsageDescription</key><string>O microfone grava o som do seu vídeo e permite que o texto acompanhe a sua voz.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>O reconhecimento de fala faz o texto acompanhar o que você lê em voz alta.</string>
</dict>
</plist>
PLIST
codesign --force --deep -s - "$APP"
if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Teleprompter Studio.app"
  cp -R "$APP" "/Applications/Teleprompter Studio.app"
  echo "Installed /Applications/Teleprompter Studio.app"
fi
