#!/bin/bash
# Usage: make-oneliners.sh [tailscale-auth-key] [max-hours, default 12]
# Without a key it mints a one-off tagged key, valid 1 day, using the Tailscale
# OAuth client in ~/.config/remote-ssh/oauth (CLIENT_ID=, CLIENT_SECRET=), or
# else uses the key saved in ~/.config/remote-ssh/authkey.
# Prints a paste-once command for Mac and for Windows. Each fetches the setup
# script from GitHub at the last pushed commit (so later pushes can't change
# what was sent) and passes it the auth key and ~/.ssh/id_ed25519.pub.
# Access ends when the remote window closes, or after max-hours at the latest.
set -euo pipefail
dir=$(dirname "$0")
key=${1:-}
if [ -z "$key" ] && [ -f ~/.config/remote-ssh/oauth ]; then
  . ~/.config/remote-ssh/oauth
  tok=$(curl -fsS https://api.tailscale.com/api/v2/oauth/token \
    -d "client_id=$CLIENT_ID" -d "client_secret=$CLIENT_SECRET" |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
  key=$(curl -fsS https://api.tailscale.com/api/v2/tailnet/-/keys \
    -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
    -d '{"capabilities":{"devices":{"create":{"reusable":false,"ephemeral":false,"preauthorized":true,"tags":["tag:remote-support"]}}},"expirySeconds":86400,"description":"remotessh"}' |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["key"])')
fi
key=${key:-$(cat ~/.config/remote-ssh/authkey)}
hours=${2:-12}
pub=$(cat ~/.ssh/id_ed25519.pub)
sha=$(git -C "$dir" rev-parse '@{u}')
base="https://raw.githubusercontent.com/chuong777/remote-ssh/$sha"

echo "Mac (Terminal):"
echo "bash -c \"\$(curl -fsSL $base/setup-mac.sh)\" setup $key '$pub' $hours"
echo
echo "Windows (PowerShell as Administrator):"
echo "powershell -NoProfile -ExecutionPolicy Bypass -Command \"[Net.ServicePointManager]::SecurityProtocol='Tls12'; & ([scriptblock]::Create((irm $base/setup-windows.ps1))) $key '$pub' $hours\""
