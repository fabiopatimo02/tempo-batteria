#!/bin/zsh
# Compila Tempo Batteria, lo mette in ~/Applications e lo fa partire all'accensione del Mac.
set -e
cd "$(dirname "$0")"
APP="${DEST:-$HOME/Applications}/Tempo Batteria.app"
AGENT="$HOME/Library/LaunchAgents/com.tempobatteria.app.plist"

mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/TempoBatteria" TempoBatteria.swift

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.tempobatteria.app</string>
  <key>CFBundleName</key><string>Tempo Batteria</string>
  <key>CFBundleExecutable</key><string>TempoBatteria</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.6.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict>
</plist>
EOF
codesign --force -s - "$APP"
[ -n "$SOLO_COMPILA" ] && exit 0

cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.tempobatteria.app</string>
  <key>ProgramArguments</key>
  <array><string>$APP/Contents/MacOS/TempoBatteria</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/com.tempobatteria.app" 2>/dev/null || true
# aspetta che la versione vecchia sia davvero chiusa
for i in {1..20}; do
  launchctl print "gui/$(id -u)/com.tempobatteria.app" >/dev/null 2>&1 || break
  sleep 0.5
done
launchctl bootstrap "gui/$(id -u)" "$AGENT"
echo "Tempo Batteria installato e avviato."
