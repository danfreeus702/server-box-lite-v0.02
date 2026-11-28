# Server Box Lite

A lightweight SSH server dashboard for macOS, **built for older Intel Macs that
lack Metal GPU support** (e.g. 2009–2010 iMacs running macOS via OpenCore Legacy
Patcher). Native AppKit + CoreGraphics — no Flutter, no Metal, no SSE4.2
requirement.

**Status:** installed and running at `/Applications/Server Box Lite.app`.

## Why this exists

The standard [ServerBox](https://github.com/lollipopkit/flutter_server_box) app
cannot run on this hardware: Flutter's macOS renderer requires Metal, and the
iMac's ATI Radeon HD 4670 predates Metal. This app reimplements the core
workflow with rendering that works on this machine.

## Features

- **Server list** — add/edit/remove servers (name, host, port, user)
- **Connection editor** — clearly labeled fields, protocol-aware defaults, and
  host/port validation before saving
- **SSH, RDP, and VNC connections** — choose a protocol in the add/edit sheet;
  use Connect to open RDP/VNC in a registered macOS client; VNC verifies the RFB handshake
- **Remmina-inspired layout** — searchable connection sidebar, overview header,
  dashboard, and a wide terminal workspace
- **Auth** — SSH key or password (password via OpenSSH askpass; stored
  base64-obfuscated in a `0600` file, not encrypted — use key auth where possible)
- **Dashboard** — CPU %, load averages, memory, swap, disk mounts, OS, uptime,
  and approximate RX/TX bytes per second across non-loopback interfaces (SSH)
- **Auto-refresh** — off / 5 / 10 / 30 / 60 s (popup, top right) + manual Refresh
- **Multi-tab SSH terminals** — browser-style tabs keep separate live sessions;
  reopening a connection selects its existing tab, and closing a tab disconnects it
- **Terminal** — real PTY (`ssh -tt`) with a minimal VT emulator (colors, cursor
  movement, screen clearing) — works for shells, `top`, logs, most TUI tools
- **Test Connection** and **Open Terminal** actions in the add/edit sheet;
  Open Terminal starts an interactive session without saving the connection
- Works against Linux, macOS and BSD servers (portable POSIX probe script)

## First run

A "This Mac" entry (localhost, SSH key auth) was pre-configured, and an SSH
keypair was generated and authorized in `~/.ssh/authorized_keys`
(comment `serverboxlite-local`). Delete that line if you don't want it.

## Data locations

| What | Where |
| --- | --- |
| Config (servers, credentials) | `~/Library/Application Support/ServerBoxLite/servers.json` (0600) |
| App SSH key | `~/Library/Application Support/ServerBoxLite/id_ed25519` |
| Known hosts | `~/Library/Application Support/ServerBoxLite/known_hosts` |

## Adding your servers

Click **＋**, fill in host/port/user, choose auth:

- **SSH key** (recommended): path to a key authorized on the server, optional passphrase
- **Password**: stored as described above

Use **Test Connection** to verify before saving. **Open Terminal** starts an
interactive SSH tab without saving the connection or its password. Use the
main **Open Terminal** button for saved connections.

RDP and VNC connections use the system app registered for `rdp://` or `vnc://`.
VNC credentials are entered in the selected VNC viewer and are not stored by
Server Box Lite.

## Rebuilding from source

```sh
cd serverbox-lite
./build.sh          # → build/Server Box Lite.app
open build/"Server Box Lite.app"
```

Requires only the Xcode Command Line Tools (`xcode-select --install`).
No external dependencies. Source lives in `src/` (Objective-C, ARC):

- `Model.m` — server model + stats model
- `Store.m` — JSON persistence
- `Probe.m` — SSH runner (NSTask), portable probe script, parser
- `StatsView.m` — custom-drawn dashboard (CoreGraphics bars)
- `VTScreen.m` — minimal VT100/xterm emulator (SGR colors, cursor ops, OSC)
- `TerminalView.m` — PTY session (forkpty + ssh) and key handling
- `AddSheetController.m` — add/edit sheet with live connection test
- `AppDelegate.m` — window, split view, table, timers, menus

## Known limits (v1)

- Terminal emulator is minimal: no 256-color/truecolor, no mouse reporting,
  no alternate-screen scrollback handling (heavy TUIs like `htop` redraw
  correctly but scrollback may be sparse)
- CPU% on BSD/macOS hosts is a per-process sum (can lag instantaneous load);
  Linux hosts get exact /proc/stat deltas
- Swap shown only when the server actually has swap configured
- Network rates are aggregate host-interface counters sampled over about one
  second, not per-connection throughput; they require SSH and are unavailable
  for RDP/VNC sessions launched in external clients
