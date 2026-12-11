#!/bin/bash
# Joins this Mac to the tailnet and lets the holder of PUBKEY in over SSH with
# passwordless sudo. The person running it chooses when that ends: when this
# window closes, after HOURS hours, or never. A LaunchDaemon does the undoing.
# Usage: setup-mac.sh <tailscale-auth-key> <ssh-public-key> [max-hours, default 12]
set -euo pipefail
AUTHKEY=${1:?usage: setup-mac.sh <tailscale-auth-key> <ssh-public-key> [max-hours]}
PUBKEY=${2:?usage: setup-mac.sh <tailscale-auth-key> <ssh-public-key> [max-hours]}
HOURS=${3:-12}
D='/Library/Application Support/remote-ssh'
ssh_was_on=0; nc -z localhost 22 2>/dev/null && ssh_was_on=1
ts_was_installed=0; { command -v tailscale || [ -d /Applications/Tailscale.app ]; } >/dev/null && ts_was_installed=1

echo "This gives remote admin access to this Mac. When should it end?"
echo "  1) When I close this window (default)"
echo "  2) After $HOURS hours (I can close this window)"
echo "  3) Never, until I remove it"
read -rp "Choose 1-3 [1]: " mode </dev/tty || true
case ${mode:-} in 2|3) ;; *) mode=1 ;; esac
if [ "$mode" = 3 ]; then expires=9999999999; else expires=$(( $(date +%s) + HOURS * 3600 )); fi

# 1. Tailscale
if command -v brew >/dev/null; then
  brew list tailscale >/dev/null 2>&1 || brew install tailscale
  sudo brew services start tailscale
  UP="sudo tailscale up"; TS=tailscale; ts_kind=brew
else
  if [ ! -d /Applications/Tailscale.app ]; then
    curl -fsSL -o /tmp/tailscale.pkg https://pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg
    sudo installer -pkg /tmp/tailscale.pkg -target /
  fi
  open -a Tailscale
  echo ">>> If macOS asks to allow the Tailscale VPN configuration, click Allow."
  TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale; UP="$TS up"; ts_kind=app
fi
for _ in $(seq 40); do $UP --authkey="$AUTHKEY" && break; sleep 3; done

# 2. Remote Login (SSH server)
sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist 2>/dev/null || true
nc -z localhost 22 || { echo "Turn on System Settings > General > Sharing > Remote Login, then rerun."; exit 1; }

# 3. Key
mkdir -p ~/.ssh && chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
grep -qxF "$PUBKEY" ~/.ssh/authorized_keys || echo "$PUBKEY" >> ~/.ssh/authorized_keys

# 4. Passwordless sudo, so commands over SSH can run as admin
echo "$(whoami) ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/remote-ssh >/dev/null
sudo chmod 440 /etc/sudoers.d/remote-ssh
sudo visudo -cf /etc/sudoers.d/remote-ssh >/dev/null || { sudo rm -f /etc/sudoers.d/remote-ssh; echo "sudoers check failed"; exit 1; }

# 5. Self-cleanup after HOURS. A rerun keeps the first expiry and first state.
if [ ! -e "$D/state" ]; then
  sudo mkdir -p "$D"
  sudo tee "$D/state" >/dev/null <<EOF
EXPIRES=$expires
KEYS='$HOME/.ssh/authorized_keys'
PUBKEY='$PUBKEY'
SSH_WAS_ON=$ssh_was_on
TS_WAS_INSTALLED=$ts_was_installed
TS_KIND=$ts_kind
EOF
  sudo tee "$D/cleanup.sh" >/dev/null <<'EOF'
#!/bin/bash
# Run by launchd every 15 min as root. Once EXPIRES passes (or a file "now"
# exists here), undoes setup-mac.sh and removes itself. To trigger early:
#   sudo touch "/Library/Application Support/remote-ssh/now"
#   sudo launchctl kickstart system/com.remote-ssh.cleanup
D='/Library/Application Support/remote-ssh'
. "$D/state"
[ -e "$D/now" ] || [ "$(date +%s)" -ge "$EXPIRES" ] || exit 0
exec >>/var/log/remote-ssh-cleanup.log 2>&1
date
if [ -f "$KEYS" ]; then grep -vxF "$PUBKEY" "$KEYS" > "$KEYS.tmp"; cat "$KEYS.tmp" > "$KEYS"; rm -f "$KEYS.tmp"; fi
rm -f /etc/sudoers.d/remote-ssh
[ "$SSH_WAS_ON" = 1 ] || launchctl unload -w /System/Library/LaunchDaemons/ssh.plist
for ts in /opt/homebrew/bin/tailscale /usr/local/bin/tailscale /Applications/Tailscale.app/Contents/MacOS/Tailscale; do
  [ -x "$ts" ] && "$ts" logout && break
done
# Tailscale was installed for this session: keep it from starting again
if [ "$TS_WAS_INSTALLED" = 0 ]; then
  if [ "$TS_KIND" = brew ]; then
    launchctl bootout system/homebrew.mxcl.tailscale; rm -f /Library/LaunchDaemons/homebrew.mxcl.tailscale.plist
  else  # the app registers its own login item, so remove the app
    pkill -x Tailscale; rm -rf /Applications/Tailscale.app
  fi
fi
rm -rf "$D" /Library/LaunchDaemons/com.remote-ssh.cleanup.plist
launchctl bootout system/com.remote-ssh.cleanup
EOF
  sudo chmod 755 "$D/cleanup.sh"
  sudo tee /Library/LaunchDaemons/com.remote-ssh.cleanup.plist >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.remote-ssh.cleanup</string>
  <key>ProgramArguments</key><array><string>$D/cleanup.sh</string></array>
  <key>StartInterval</key><integer>900</integer>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
  sudo launchctl bootstrap system /Library/LaunchDaemons/com.remote-ssh.cleanup.plist
fi

echo "Done. Send back: $(whoami)@$($TS ip -4 | head -1)"
case $mode in
  1) # Clean up as soon as this script ends: Enter, Ctrl+C or closing the window
     me=$$
     nohup bash -c "while kill -0 $me 2>/dev/null; do sleep 2; done
       sudo touch '$D/now'; sudo launchctl kickstart system/com.remote-ssh.cleanup" >/dev/null 2>&1 &
     echo "Keep this window open while troubleshooting. Press Enter or close it to end access."
     echo "(If it is never closed, access ends after $HOURS hours.)"
     read -r _ </dev/tty || true ;;
  *) [ "$mode" = 2 ] && echo "Access ends after $HOURS hours. You can close this window."
     echo "To end access sooner, run:"
     echo "  sudo touch '$D/now'; sudo launchctl kickstart system/com.remote-ssh.cleanup" ;;
esac
