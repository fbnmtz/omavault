#!/usr/bin/env bash
set -euo pipefail

echo "Installing KeePassXC through Omarchy..."
omarchy pkg add keepassxc
echo "KeePassXC and keepassxc-cli are installed."
