#!/bin/bash
# Build NetlogReset.app into ~/Applications and start it. It then starts at login.
# One-time: let new-mac.sh change the MAC without a password (the app cannot type one):
#   f=$(mktemp); echo "$USER ALL=(root) NOPASSWD: /sbin/ifconfig en0 ether *" > $f && sudo visudo -cf $f && sudo install -m 440 -o root -g wheel $f /etc/sudoers.d/netlog-mac
set -e
cd "$(dirname "$0")"
A=~/Applications/NetlogReset.app
mkdir -p "$A/Contents/MacOS"
swiftc -O main.swift -o "$A/Contents/MacOS/NetlogReset"
"$A/Contents/MacOS/NetlogReset" --test
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.netlog.reset</string>
<key>CFBundleName</key><string>NetlogReset</string>
<key>CFBundleExecutable</key><string>NetlogReset</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>NSLocationUsageDescription</key><string>Shows the Wi-Fi name in the Watch menu item.</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Shows the Wi-Fi name in the Watch menu item.</string>
</dict></plist>
P
codesign -s - -f "$A"
pkill -x NetlogReset || true
open "$A"
