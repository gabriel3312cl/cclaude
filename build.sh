#!/bin/sh
# Compila y arma build/CClaude.app. Con "install" además lo copia a /Applications,
# que es donde lo buscan los lanzadores y el vigilante.
set -e
cd "$(dirname "$0")"
swift build -c release
APP="build/CClaude.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/CClaude "$APP/Contents/MacOS/CClaude"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>CClaude</string>
    <key>CFBundleIdentifier</key><string>dev.cclaude.manager</string>
    <key>CFBundleName</key><string>CClaude</string>
    <key>CFBundleDisplayName</key><string>CClaude</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "Listo: $APP"
if [ "$1" = "install" ]; then
    rm -rf /Applications/CClaude.app
    cp -R "$APP" /Applications/CClaude.app
    # Si el vigilante está activo, se registra de nuevo: con solo reiniciarlo, launchd rechaza
    # el binario nuevo porque su firma cambió (OS_REASON_CODESIGNING).
    if [ -f "$HOME/Library/LaunchAgents/dev.cclaude.watcher.plist" ]; then
        /Applications/CClaude.app/Contents/MacOS/CClaude --watcher on
    fi
    echo "Instalado: /Applications/CClaude.app"
fi
