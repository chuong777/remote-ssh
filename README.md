# remote-support

Remote troubleshooting of a Mac or Windows PC over Tailscale, two ways:

- **SSH support** (`setup-mac.sh`, `setup-windows.ps1`): temporary admin SSH access for the helper.
- **RustDesk support** (`rustdesk-mac.sh`, `rustdesk-windows.ps1`): screen sharing through the helper's own RustDesk server.

## SSH support

The person being helped pastes one command. It:

1. Installs Tailscale if it's missing and joins the helper's tailnet with a one-off auth key, tagged `tag:remote-support`.
2. Turns on the SSH server and adds the helper's public key. On a Mac it also allows passwordless `sudo`; on Windows, admin SSH sessions already run elevated.
3. Asks the person when access should end:
   1. when they close the window (default; it also ends after the max hours if the window is never closed or the machine reboots),
   2. after the max hours (default 12), with the window free to close, or
   3. never, until they remove it.
4. Logs every command the helper runs to `remote-ssh-commands.log` in the person's home folder. In mode 1 the window also shows them live.

When access ends, everything it changed is undone (the log is kept): the key, the `sudo` rule, the SSH server if it was off before, and the Tailscale sign-in. If the script installed Tailscale, cleanup also stops it from starting again.

## RustDesk support

The person being helped pastes one command. It:

1. Joins the helper's tailnet the same way, tagged `tag:remote-support`.
2. Installs the official RustDesk from its GitHub release (on Windows, with its background service).
3. Points RustDesk at the helper's server and prints the RustDesk ID to send back.

On a Mac the person still has to allow RustDesk's background service and turn it on under Screen Recording and Accessibility; the script opens those settings. Each connection is approved by the person (Accept, or the one-time password). Nothing is cleaned up afterwards: RustDesk and Tailscale stay installed.

The server runs `hbbs -k _` and `hbbr -k _` on a host tagged `tag:rustdesk-server`, with no public ports; clients reach it only over Tailscale.

## Tailnet policy (once)

Without this, a remote machine on your tailnet can reach all your other devices. In the [access controls](https://login.tailscale.com/admin/acls), add:

```json
"tagOwners": { "tag:remote-support": ["autogroup:admin"] },
```

and in the allow-all rule (under `grants` or `acls`), change `"src": ["*"]` to `"src": ["autogroup:member"]`. Your own devices can still reach everything, including remote machines; tagged remote machines can accept connections but can't start any. Until the tag is defined, the setup script stops at the Tailscale step.

For RustDesk support, also add `"tag:rustdesk-server": ["autogroup:admin"]` to `tagOwners` and this grant, so remote machines can reach the RustDesk server's ports and nothing else:

```json
{"src": ["tag:remote-support"], "dst": ["tag:rustdesk-server"], "ip": ["tcp:21115-21117", "udp:21116"]},
```

## Helper

```bash
./make-oneliners.sh ssh [max-hours]   # SSH support
./make-oneliners.sh rustdesk           # RustDesk support
```

Each run mints a one-off Tailscale key (tagged, valid 1 day) through a Tailscale OAuth client allowed only to create `tag:remote-support` keys, saved in `~/.config/remote-ssh/oauth` (`CLIENT_ID=`, `CLIENT_SECRET=`). The RustDesk server's address and key come from `~/.config/remote-ssh/rustdesk` (`RD_HOST=`, `RD_KEY=`). The printed commands contain the Tailscale key, so send them privately.

## Ending SSH access early, or removing permanent access

- Mac: `sudo touch "/Library/Application Support/remote-ssh/now"; sudo launchctl kickstart system/com.remote-ssh.cleanup`
- Windows: `Start-ScheduledTask remote-ssh-cleanup`
