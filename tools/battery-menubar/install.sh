#!/bin/bash
# Copies the built app to ~/Applications and launches it.
set -euo pipefail
cd "$(dirname "$0")"
[ -d KeyboardBattery.app ] || ./build.sh
pkill -x KeyboardBattery 2>/dev/null || true
mkdir -p ~/Applications
rm -rf ~/Applications/KeyboardBattery.app
cp -R KeyboardBattery.app ~/Applications/
open ~/Applications/KeyboardBattery.app
echo "Installed to ~/Applications/KeyboardBattery.app"
