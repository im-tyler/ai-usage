#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

if [ -w /Applications ]; then
    DEST="/Applications/Z.ai Usage.app"
else
    mkdir -p "$HOME/Applications"
    DEST="$HOME/Applications/Z.ai Usage.app"
fi

pkill -x ZaiUsage 2>/dev/null || true
sleep 0.5

rm -rf "$DEST"
cp -R "build/ZaiUsage.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

open "$DEST"
echo "Installed and launched: $DEST"
