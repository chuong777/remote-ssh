# remote-ssh

Temporary admin SSH access to a Mac or Windows PC over Tailscale, for remote troubleshooting.

The person being helped pastes one command. It:

1. Installs Tailscale if it's missing and joins the helper's tailnet with a one-off auth key.
2. Turns on the SSH server and adds the helper's public key. On a Mac it also allows passwordless `sudo`; on Windows, admin SSH sessions already run elevated.
3. Waits while the window stays open. Press Enter or close the window to end access.

When access ends, everything it changed is undone: the key, the `sudo` rule, the SSH server if it was off before, and the Tailscale sign-in. If the script installed Tailscale, cleanup also stops it from starting again. If the window is never closed, or the machine reboots, cleanup still runs after the max hours (default 12).

## Helper

```bash
./make-oneliners.sh tskey-auth-… [max-hours]
```

Make the key at https://login.tailscale.com/admin/settings/keys (one-off, short expiry). The printed commands contain it, so send them privately.

## Ending access early

- Mac: `sudo touch "/Library/Application Support/remote-ssh/now"; sudo launchctl kickstart system/com.remote-ssh.cleanup`
- Windows: `Start-ScheduledTask remote-ssh-cleanup`
