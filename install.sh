#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

if [ -w /Applications ]; then
    DEST="/Applications/AI Usage.app"
else
    mkdir -p "$HOME/Applications"
    DEST="$HOME/Applications/AI Usage.app"
fi

pkill -x AIUsage 2>/dev/null || true
pkill -x ZaiUsage 2>/dev/null || true
sleep 0.5

rm -rf "$DEST" "/Applications/Z.ai Usage.app" "$HOME/Applications/Z.ai Usage.app"
rm -rf "/Applications/ZaiUsage.app" "$HOME/Applications/ZaiUsage.app"
cp -R "build/AIUsage.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

open "$DEST"
echo "Installed and launched: $DEST"
