#!/bin/bash
# Usage: make-oneliners.sh [tailscale-auth-key] [max-hours, default 12]
# The key defaults to the one saved in ~/.config/remote-ssh/authkey.
# Prints a paste-once command for Mac and for Windows. Each fetches the setup
# script from GitHub at the last pushed commit (so later pushes can't change
# what was sent) and passes it the auth key and ~/.ssh/id_ed25519.pub.
# Access ends when the remote window closes, or after max-hours at the latest.
set -euo pipefail
dir=$(dirname "$0")
key=${1:-$(cat ~/.config/remote-ssh/authkey)}
hours=${2:-12}
pub=$(cat ~/.ssh/id_ed25519.pub)
sha=$(git -C "$dir" rev-parse '@{u}')
base="https://raw.githubusercontent.com/chuong777/remote-ssh/$sha"

echo "Mac (Terminal):"
echo "bash -c \"\$(curl -fsSL $base/setup-mac.sh)\" setup $key '$pub' $hours"
echo
echo "Windows (PowerShell as Administrator):"
echo "powershell -NoProfile -ExecutionPolicy Bypass -Command \"[Net.ServicePointManager]::SecurityProtocol='Tls12'; & ([scriptblock]::Create((irm $base/setup-windows.ps1))) $key '$pub' $hours\""
