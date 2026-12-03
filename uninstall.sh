#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

pkill -x AIUsage 2>/dev/null || true
pkill -x ZaiUsage 2>/dev/null || true
sleep 0.3

rm -rf "/Applications/AI Usage.app" "$HOME/Applications/AI Usage.app"
rm -rf "/Applications/Z.ai Usage.app" "$HOME/Applications/Z.ai Usage.app"
rm -rf "/Applications/ZaiUsage.app" "$HOME/Applications/ZaiUsage.app"
rm -rf "$HOME/Library/Application Support/AIUsage" "$HOME/Library/Application Support/ZaiUsage"

echo "Uninstalled AI Usage and its saved settings."
echo "If a login item remains, remove it in System Settings > General > Login Items."
