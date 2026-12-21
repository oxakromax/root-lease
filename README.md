# root-lease

**English** · [Español](README.es.md) · [Português](README.pt.md)

Temporary `sudo` access that lives **100% in RAM (`tmpfs`)**, is **approved with a PIN or from your phone**, and expires automatically through `systemd`.

It is meant for giving AI agents (Claude Code, Antigravity, Codex, etc.) or scripts without a TTY `root` access for a controlled window (`15m`, `30m`, `1h`, up to `8h`) without typing your password for every command or leaving permanent `NOPASSWD` rules on disk.

root-lease speaks English, Spanish and Portuguese. See [Language](#language).

## How it works

- When `root-lease 30m` runs (from your terminal or from an agent), a **graphical dialog** opens (GTK4 + Libadwaita by default, or PyQt6 / `pinentry` as alternatives) showing:
  - The **requested duration**
  - **Which process** asked for it
  - A field for your **approval PIN** (and a 5-minute countdown before it closes by itself)
- If you have [Countersign](https://countersign.slimes.dev) (`csign`) paired, the same request **also reaches your phone** and you can approve it with your fingerprint. The first answer wins; the other one is withdrawn. Without a graphical session (over SSH, for example) the phone is enough.
- On approval:
  - It creates `/run/root-lease/lease` in **RAM (`tmpfs`)**, checked with `visudo -cf` and loaded through `@includedir /run/root-lease`.
  - It schedules a transient `systemd` timer (`root-lease-expire.timer`) that **deletes the file automatically when it expires** and shows a desktop notification.
- **Nothing survives a shutdown or reboot:** `/run` lives in `tmpfs`, so if you turn the PC off or the power goes out, the permission is physically gone from RAM. No daemons or resident processes keep running in the background either.

## Security

- **`scrypt` hash readable only by `root`:** `/etc/root-lease/pin.hash` (`0600 root:root`).
- **Brute-force protection:** a 2 s delay per failure and a **15-minute lockout after 3 failed attempts** (closing the dialog does not count as a failure).
- **Changing the PIN or unlocking (`set-pin` / `unlock`)** always asks for your real Linux password (`sudo -k`).
- **Bounded duration:** between `10s` and `8h` (the maximum is fixed in the helper).
- **Minimal `sudoers` rule:** it only allows `NOPASSWD` for `/usr/local/sbin/root-lease-grant`, which requires the PIN before granting any lease.

### Approving from the phone

- `install.sh` turns it on by itself if it finds `csign` paired. If you install Countersign later, or pair another phone, run `root-lease link-phone`. `root-lease unlink-phone` turns it off. Both ask for your real Linux password.
- **`root` does not trust `csign`.** `csign` runs as your user and only carries the messages. The helper keeps its own copy of the phone's public key (`/etc/root-lease/phone.json`) and checks that the signature covers exactly the duration, the requester and the time of this request. Replacing `csign` or replaying an old approval does not grant access.
- Only the signature that requires a fingerprint counts. The phone's automatic answers and Countersign's desktop app do not.
- Rejecting on the phone closes the dialog, and cancelling the dialog withdraws the request from the phone. If the phone or the network fails, the PIN still works. While the PIN is locked after failed attempts, the phone cannot be used either.
- It needs `openssl` and a `csign` version with `aprobar --comprobante`.
- Upgrading from vistobueno (`vb`, Countersign's former name): a `phone.json` written by older versions still works if its path points to an existing binary. Otherwise run `root-lease link-phone` again.

## Requirements and dependencies

- Linux with `systemd`, `sudo` and `/run` mounted as `tmpfs`.
- **`./install.sh` installs any missing dependencies** (Python 3, `notify-send` and **GTK4 + Libadwaita**, or **PyQt6** with `--ui qt`) using your distro's package manager:
  - **Arch / EndeavourOS / Manjaro** (`pacman`)
  - **Ubuntu / Debian / Mint / Pop!_OS** (`apt`)
  - **Fedora / RHEL** (`dnf`)
  - **openSUSE** (`zypper`)
- If you prefer to install dependencies yourself, pass `--no-deps`. Without GTK4 or PyQt6, it falls back to `pinentry`.

## Installation

```bash
git clone https://github.com/oxakromax/root-lease.git
cd root-lease
./install.sh
```

Useful installer options:

```bash
./install.sh --ui gtk          # force GTK4 + Libadwaita (installed if missing)
./install.sh --ui qt           # use the PyQt6 dialog (installed if missing)
./install.sh --timeout 180     # change the dialog timeout (default: 300s)
./install.sh --lang es         # fix the language: en, es or pt (default: your locale's)
./install.sh --no-deps         # skip automatic package installation
```

## Usage

```bash
root-lease 30m           # open the PIN dialog and enable sudo for 30 min (default: 30m)
root-lease 1h            # enable it for 1 hour (formats: 15m, 30m, 1h, 1h30m, up to 8h)
root-lease status        # show whether a lease is active and how long is left
root-lease off           # revoke access right away
root-lease set-pin       # change the PIN (asks for your real sudo password)
root-lease unlock        # clear the lockout after 3 wrong PINs (asks for real sudo)
root-lease link-phone    # also allow approving from the phone (asks for real sudo)
root-lease unlink-phone  # back to the PIN only (asks for real sudo)
```

## Language

Messages, the PIN dialog, notifications and the text shown on the phone come in English, Spanish or Portuguese:

- `./install.sh --lang en|es|pt` fixes the language for everything.
- Without `--lang`, root-lease follows your locale (`LC_ALL`, `LC_MESSAGES`, `LANG`, `LANGUAGE`): `es_*` gives Spanish, `pt_*` Portuguese, and anything else English.

## AI agent integration (`CLAUDE.md` / `GEMINI.md` / `AGENTS.md`)

You can add this block to your global instructions (for example `~/.claude/CLAUDE.md` or `~/.gemini/GEMINI.md`):

```markdown
## Temporary root access (`root-lease`)
For local tasks that need `sudo` without a TTY, there is `root-lease`, which enables passwordless `sudo` in RAM only (`/run/root-lease` on `tmpfs`; it is deleted when the timer expires or the PC shuts down or reboots).
- Before asking for root, check with `sudo -n true` (or `root-lease status`) whether a lease is already active.
- If `sudo -n true` fails and you need to run commands as root, briefly explain why you need root and run `root-lease 30m` (or a suitable duration, max `8h`). It opens a graphical dialog showing the duration and the requesting process, to approve with a PIN or cancel; if a phone is linked, the request also reaches it to approve with a fingerprint. It waits up to 5 minutes: give the command that long. Then use `sudo` as usual.
- If the user cancels the dialog, rejects on the phone, or the PIN is locked, do not retry in a loop: report it and wait.
- When the root tasks are done, remind the user of (or offer to run) `root-lease off` to revoke early.
```

## Uninstall

```bash
./uninstall.sh
```
