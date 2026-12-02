#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

pkill -x ZaiUsage 2>/dev/null || true
sleep 0.3

rm -rf "/Applications/Z.ai Usage.app" "$HOME/Applications/Z.ai Usage.app"
rm -rf "$HOME/Library/Application Support/ZaiUsage"

echo "Uninstalled Z.ai Usage and its saved API key."
echo "If a login item remains, remove it in System Settings > General > Login Items."
