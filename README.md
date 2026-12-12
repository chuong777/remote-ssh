# remote-support

Temporary admin SSH access to a Mac or Windows PC over Tailscale, for remote troubleshooting.

The person being helped pastes one command. It:

1. Installs Tailscale if it's missing and joins the helper's tailnet with a one-off auth key, tagged `tag:remote-support`.
2. Turns on the SSH server and adds the helper's public key. On a Mac it also allows passwordless `sudo`; on Windows, admin SSH sessions already run elevated.
3. Asks the person when access should end:
   1. when they close the window (default; it also ends after the max hours if the window is never closed or the machine reboots),
   2. after the max hours (default 12), with the window free to close, or
   3. never, until they remove it.
4. Logs every command the helper runs to `remote-ssh-commands.log` in the person's home folder. In mode 1 the window also shows them live.

When access ends, everything it changed is undone (the log is kept): the key, the `sudo` rule, the SSH server if it was off before, and the Tailscale sign-in. If the script installed Tailscale, cleanup also stops it from starting again.

## Tailnet policy (once)

Without this, a remote machine on your tailnet can reach all your other devices. In the [access controls](https://login.tailscale.com/admin/acls), add:

```json
"tagOwners": { "tag:remote-support": ["autogroup:admin"] },
```

and in the allow-all rule (under `grants` or `acls`), change `"src": ["*"]` to `"src": ["autogroup:member"]`. Your own devices can still reach everything, including remote machines; tagged remote machines can accept connections but can't start any. Until the tag is defined, the setup script stops at the Tailscale step.

## Helper

```bash
./make-oneliners.sh tskey-auth-… [max-hours]
```

Make the key at https://login.tailscale.com/admin/settings/keys (one-off, short expiry). The printed commands contain it, so send them privately.

## Ending access early, or removing permanent access

- Mac: `sudo touch "/Library/Application Support/remote-ssh/now"; sudo launchctl kickstart system/com.remote-ssh.cleanup`
- Windows: `Start-ScheduledTask remote-ssh-cleanup`
