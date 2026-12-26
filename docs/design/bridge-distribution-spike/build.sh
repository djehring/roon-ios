#!/bin/sh
# Builds the spike menu-bar app: main.swift + a Node runtime + a single-file bridge.
#
#   ./build.sh <bridge-dir> [node-binary]
#
# <bridge-dir> holds app.js (the bridge with dependencies inlined) and web/ (the
# built Angular client). To make app.js, build roon-web-api with these changes to
# webpack.config.js: remove `externals: [nodeExternals()]`, set
# `resolve.extensions` to [".ts", ".js", ".json"], and add
# `new webpack.optimize.LimitChunkCountPlugin({ maxChunks: 1 })`.
#
# If a real bridge is already on the network, first give this build its own
# `extension_id` and display name (roon-extension.ts) and Bonjour type
# (mdns-advertiser.ts), and list that type in NSBonjourServices below. Otherwise
# Roon and the iPhone see two bridges with the same identity.
#
# Environment:
#   OUT        where the .app is written (default: $TMPDIR/house-remote-spike)
#   BUNDLE_ID  bundle identifier (default: org.jehring.houseremote.spike)
#
# Expect the Local Network prompt after every rebuild. With ad-hoc signing,
# macOS honours an Allow only for the exact binary that was allowed, so a
# rebuilt app is asked again even when its BUNDLE_ID is unchanged, and is
# blocked until the prompt is answered.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
BRIDGE=${1:?usage: build.sh <bridge-dir> [node-binary]}
NODE=${2:-$(command -v node)}
OUT=${OUT:-${TMPDIR:-/tmp}/house-remote-spike}
BUNDLE_ID=${BUNDLE_ID:-org.jehring.houseremote.spike}
APP="$OUT/House Remote Spike.app"

[ -f "$BRIDGE/app.js" ] || { echo "no app.js in $BRIDGE" >&2; exit 1; }
[ -d "$BRIDGE/web" ] || { echo "no web/ in $BRIDGE" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/bridge"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>House Remote Spike</string>
  <key>CFBundleDisplayName</key><string>House Remote Spike</string>
  <key>CFBundleExecutable</key><string>HouseRemoteSpike</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>House Remote Server finds Roon Server and your iPhone on your home network.</string>
  <key>NSBonjourServices</key><array><string>_roon-web-stack._tcp</string></array>
</dict></plist>
EOF

swiftc -O -o "$APP/Contents/MacOS/HouseRemoteSpike" "$HERE/main.swift" -framework AppKit

cp "$BRIDGE/app.js" "$HERE/sood-probe.js" "$APP/Contents/Resources/bridge/"
cp -R "$BRIDGE/web" "$APP/Contents/Resources/bridge/web"

# Node must carry our signing identifier. With the stock Node.js signature, macOS
# applies whatever Local Network decision the Mac already holds for a tool called
# "node" and never asks about this app.
cp "$NODE" "$APP/Contents/Helpers/node"
codesign --force -s - -i "$BUNDLE_ID.node" "$APP/Contents/Helpers/node"
codesign --force -s - "$APP"
codesign --verify --strict "$APP"

echo "$APP"
