#!/bin/bash
# Joins this Mac to the helper's tailnet and installs RustDesk, pointed at the
# helper's RustDesk server (reachable only over Tailscale).
# Usage: rustdesk-mac.sh <tailscale-auth-key> <rustdesk-server> <rustdesk-key>
set -euo pipefail
usage="usage: rustdesk-mac.sh <tailscale-auth-key> <rustdesk-server> <rustdesk-key>"
AUTHKEY=${1:?$usage}
RDHOST=${2:?$usage}
RDKEY=${3:?$usage}
APP=/Applications/RustDesk.app

# 1. Tailscale. The tag lets this Mac reach the RustDesk server and nothing else.
if command -v brew >/dev/null; then
  brew list tailscale >/dev/null 2>&1 || brew install tailscale
  sudo brew services start tailscale
  UP="sudo tailscale up"
else
  if [ ! -d /Applications/Tailscale.app ]; then
    curl -fsSL -o /tmp/tailscale.pkg https://pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg
    sudo installer -pkg /tmp/tailscale.pkg -target /
  fi
  open -a Tailscale
  echo ">>> If macOS asks to allow the Tailscale VPN configuration, click Allow."
  UP="/Applications/Tailscale.app/Contents/MacOS/Tailscale up"
fi
ok=0
for _ in $(seq 40); do $UP --authkey="$AUTHKEY" --advertise-tags=tag:remote-support && { ok=1; break; }; sleep 3; done
[ "$ok" = 1 ] || { echo "Tailscale sign-in failed."; exit 1; }

# 2. RustDesk, from its official GitHub release
if [ ! -d "$APP" ]; then
  arch=$(uname -m); [ "$arch" = arm64 ] && arch=aarch64
  url=$(curl -fsSL https://api.github.com/repos/rustdesk/rustdesk/releases/latest |
    grep -oE "https://[^\"]+-$arch\.dmg" | head -1)
  curl -fsSL -o /tmp/rustdesk.dmg "$url"
  mnt=$(hdiutil attach -nobrowse -readonly /tmp/rustdesk.dmg | awk -F'\t' '/\/Volumes\//{print $NF}')
  sudo cp -R "$mnt/RustDesk.app" /Applications/
  hdiutil detach -quiet "$mnt"; rm -f /tmp/rustdesk.dmg
fi

# 3. Point it at the server: set the options in RustDesk2.toml, for this user
# and for root (RustDesk's background service runs as root).
pkill -x RustDesk 2>/dev/null || true
set_options() {  # reads a RustDesk2.toml on stdin, writes it back with our server
  awk -v h="$RDHOST" -v k="$RDKEY" '
    function ours() { print "custom-rendezvous-server = \x27" h "\x27"; print "relay-server = \x27" h "\x27"; print "key = \x27" k "\x27" }
    /^\[/ { inopt = ($0 == "[options]") }
    $0 == "[options]" { print; ours(); done = 1; next }
    inopt && /^(custom-rendezvous-server|relay-server|api-server|key) *=/ { next }
    { print }
    END { if (!done) { print ""; print "[options]"; ours() } }'
}
cfg="Library/Preferences/com.carriez.RustDesk/RustDesk2.toml"
mkdir -p "$(dirname ~/"$cfg")"
{ cat ~/"$cfg" 2>/dev/null || true; } | set_options > ~/"$cfg.new" && mv ~/"$cfg.new" ~/"$cfg"
sudo mkdir -p "$(dirname "/var/root/$cfg")"
{ sudo cat "/var/root/$cfg" 2>/dev/null || true; } | set_options | sudo tee "/var/root/$cfg" >/dev/null

# 4. Start it. macOS only lets the person grant screen and input access.
open -a RustDesk
open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
id=""
for _ in $(seq 15); do id=$("$APP/Contents/MacOS/RustDesk" --get-id 2>/dev/null | tr -d '[:space:]'); [ -n "$id" ] && break; sleep 2; done
echo
echo "Done. Next, on this Mac:"
echo "  1. If RustDesk asks to install its background service, allow it (admin password)."
echo "  2. In System Settings, turn RustDesk on under Screen Recording and under Accessibility."
echo "  3. Send your helper this RustDesk ID: ${id:-(shown in the RustDesk window)}"
echo "     When they connect, click Accept, or read them the one-time password RustDesk shows."
