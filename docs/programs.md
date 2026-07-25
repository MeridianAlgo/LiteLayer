# Programs

Import runnable programs from GitHub and LiteLayer keeps them running on the Pi —
continuously, in the background, through crashes and reboots. Manage everything
from **Settings → Programs**.

> **Making a repo LiteLayer-ready?** This page is the only document you need —
> hand it to a developer (or an AI) as-is. [api.md](api.md) is separate: it's
> for driving LiteLayer itself from a terminal or script (importing, starting,
> checking status over HTTP), not for writing a program.

## The AI prompt — make any project LiteLayer-ready

Have an app (or an idea) but don't want to restructure it by hand? Paste the
prompt below into any AI (Claude, ChatGPT, Copilot, …) along with your code —
or click **Copy AI prompt** in Settings → Programs. The result imports cleanly.

```text
Convert this project into a self-hostable, always-running program that a home
server (LiteLayer, a Raspberry Pi NAS) can import from GitHub and keep running
24/7 as a background service. Apply ALL of the following:

1. Long-running: the app must be a persistent process (a server or a worker
   loop) that never exits on its own. No one-shot scripts — the supervisor
   restarts exited processes forever, so a script that finishes becomes a
   crash loop. Crashing on a fatal error is fine; it gets restarted.
2. Start command: make it auto-detectable — a package.json "start" script, a
   main.py / app.py / server.py entry file (Python), or index.js (Node). If
   none of those fit, state the exact one-line start command in the README
   (it runs from the repo root via bash).
3. Dependencies: declare ALL of them in requirements.txt (Python — installed
   into a private venv) or package.json (Node — npm install --omit=dev).
   Nothing else gets installed for you.
4. Config and secrets: read every key, token and setting from environment
   variables (os.environ / process.env), with sensible defaults where
   possible. Never commit secrets — the host injects them as env vars.
5. If it serves a web page: listen on 0.0.0.0 at the port given by the PORT
   environment variable (fall back to a fixed default and say what it is).
   It is also reverse-proxied under the path /apps/<name>/, so use relative
   URLs for every asset and link (no absolute /static/... paths), and stick
   to plain HTTP — WebSockets and server-sent events don't pass the proxy.
   A web page is optional; a headless worker is fine.
6. Data: write any files or state to a path inside the app's own folder
   (relative paths) or one taken from an env var — it runs from its cloned
   repo directory.
7. Finish by telling me: the GitHub repo to import, the start command (if
   not auto-detectable), and the web port (if any).
```

## What every program must have

| Requirement | Details |
|---|---|
| **Long-running process** | The start command must keep running (a server, a worker loop, a bot). One-shot scripts exit immediately and systemd will restart them forever — that's a crash loop, not a program. |
| **Status** | Every program always shows a live status in the UI (see the table below). There is no "unknown by design" state — if it can't be determined the card says so. |
| **Runs in the background** | Each program gets its own systemd unit (`litelayer-prog-<name>`) with `Restart=always`, started on boot. No terminal session required. |
| **Web UI — optional** | If the program serves a web page, give it a **web port** at import time. The card then shows a LAN link, and a **global link** when the Cloudflare tunnel or Tailscale is on. Programs without a web UI are fine — they just show status and logs. |
| **Declared dependencies** | `requirements.txt` (Python — installed into a per-program `.venv`) or `package.json` (Node — `npm install --omit=dev`). Anything else must be preinstalled on the Pi. |
| **Config via environment variables** | Never commit keys or tokens. Read them from environment variables (`os.environ`, `process.env`) and set them in LiteLayer's per-program Secrets store (below). |

## Importing

Paste a GitHub URL (`https://github.com/owner/repo` or just `owner/repo`) into
**Settings → Programs → Import from GitHub**. LiteLayer clones the repo to
`/opt/litelayer/programs/<name>`, installs declared dependencies, writes the
systemd unit and starts it.

**Start command** is auto-detected if you leave it blank, in this order:

1. `package.json` with a `start` script → `npm start`
2. `main.py` / `app.py` / `server.py` → `python3 <file>` (the `.venv` python when a `requirements.txt` exists)
3. `index.js` → `node index.js`

If nothing is detected the program lands in **Needs command** — click
*Set start command* on its card. The command runs from the program's folder via
`bash -lc`, so anything you could type in a shell works.

### Private repositories

Private GitHub repos work too — open **Options** on the import form and paste a
GitHub **access token** with read access to the repo (a fine-grained
`github_pat_…` scoped to just that repository is best; classic `ghp_…` works).
The clone, the periodic update checks and every **Update** pull all use it.

How the token is protected:

- Stored only in LiteLayer's root-only registry (`0600`) on the Pi — never in
  the cloned repo's `.git/config`, never in the repo URL, and never visible in
  the process list (it's passed to git as environment config, base64-encoded).
- The API never returns it — cards just show a **Private repo** chip. Click
  the chip to replace the token (e.g. after rotating it on GitHub) or remove it.
- Deleted with the program.

**Already-imported programs** can get a token too — did a repo go private
after you imported it, or was it imported before tokens existed? Click
**Add token** on its card (or `PUT /api/programs/{name}` with `{token}`) and
update checks and pulls start authenticating immediately; no re-import needed.

## Statuses

| Status | Meaning |
|---|---|
| **Importing…** | Cloning / installing dependencies / starting. The card shows which phase. |
| **Running** | The systemd unit is active. Green pulsing dot. |
| **Stopped** | Stopped by you (Stop also disables start-on-boot; Start re-enables it). |
| **Failed** | The process keeps exiting — check **Logs** on the card. |
| **Needs command** | Imported, but no start command detected or set. |
| **Import failed** | Clone or dependency install failed; the error shows on the card. Remove and re-import after fixing. |

## Web UIs and the global link

A program that listens on its web port (the port is also passed to it as the
`PORT` environment variable — honor it if you can) gets:

- **LAN link** — `http://<pi-address>:<port>`, for devices on your network/VPN.
- **Global link** — `https://<host>/apps/<name>/`, reverse-proxied through
  LiteLayer. The host is the Cloudflare tunnel domain when the tunnel
  (Settings → System) is connected, otherwise your Tailscale MagicDNS name or
  Tailscale IP when Tailscale is running. A Cloudflare link works from anywhere
  in the world; a Tailscale link works on any device signed in to your tailnet
  (via Caddy on 443 — accept the local-cert warning on plain IPs).

**Public vs private:** the global link is **public by default** — anyone with
the URL can open the program (that's the point of sharing it). Flip the chip on
the card to **Private** to require a LiteLayer sign-in instead.

Global-link limitations (the LAN link has none of these):

- The program is served under the `/apps/<name>/` path. Pages that reference
  assets by absolute path (`/static/app.js`) will 404 through the global link —
  use relative paths or make the base path configurable.
- WebSockets and server-sent events are not proxied. Plain HTTP only.

## Show on a monitor (HDMI kiosk)

Plug a monitor into the Pi's HDMI port and any program with a web port gets a
**Show on monitor** chip on its card — click it and the program's web UI opens
fullscreen on that screen (a kiosk: no browser bars, no desktop). Click
**On monitor** to turn it off.

How it works and what to know:

- One-time setup on the Pi: `sudo apt install cage chromium-browser`. The chip
  tells you if the tools are missing.
- The chip is there for **every program with a web port** — already-installed
  ones included, monitor plugged in or not. With no monitor attached, turning
  it on simply arms the kiosk: the program appears the moment you plug one in.
  LiteLayer still detects the connector state and says so in the chip and toast.
- One program on the monitor at a time — it's one HDMI port. Showing a new one
  replaces the old one.
- **Always on.** Once shown, the display survives reboots — the Pi boots
  straight back into the program's screen, no SSH session or manual command
  involved. Click the chip again to turn it off.
- No keyboard or mouse required (but a plugged-in one works, e.g. for a
  touchscreen dashboard). Turning the kiosk on pulls the program's own
  service up if it isn't running, then waits (up to 3 minutes) for its port
  to actually answer before opening the browser — so a slow starter shows
  its page, not an error screen. When the program on screen is updated (OTA)
  or restarted, the kiosk restarts with it — the browser never sits on a
  dead page.
- It renders `http://127.0.0.1:<port>/` locally — no login page, no proxy
  path, so absolute asset paths that break the global link are fine here.
- Removing the program (or clearing its web port) turns the kiosk off;
  changing its port re-points the kiosk automatically.
- **USB monitors (DisplayLink) work too** — not just HDMI. The launcher
  checks what kind of display is attached on every start. HDMI: cage drives
  the connected card directly. USB DisplayLink: cage renders on the Pi's
  GPU and scans out on the DisplayLink device (found via
  `/dev/dri/by-path`, so USB plug order can't break it across reboots).
  One-time installs: `sudo apt install cage seatd chromium-browser`, plus —
  USB monitors only — the DisplayLink driver
  ([displaylink-debian](https://github.com/AdnanHodzic/displaylink-debian)
  for DL-3xxx and newer chips, i.e. USB 3.0 monitors). The Show button tells
  you exactly what's missing.
- **Monitor command (optional)** — some programs need a command run every
  time they go on the screen (warm a cache, regenerate the page, poke an
  API). Click **Monitor cmd** on the card and enter it: it runs from the
  program's folder via bash on **every kiosk start**, fired as its
  own short-lived unit (`litelayer-kiosk-cmd`, capped at 2 minutes) fully
  detached from the kiosk — so a command that fails, hangs or even wedges in
  the kernel can never hold the screen black or block a kiosk restart. Its
  output lands in `journalctl -u litelayer-kiosk-cmd`.

## Secrets (repository secrets)

GitHub repository secrets live in GitHub Actions and **never leave GitHub** —
they are not cloned with your code. LiteLayer has its own store for the same
job: on a program's card, click **Secrets** and enter one `KEY=VALUE` per line
(blank lines and `#` comments are fine).

How LiteLayer stores them:

- One file per program at `/etc/litelayer/program-env/<name>.env`, permissions
  `0600` (root-only). Never inside the cloned repo folder — a `git pull` or
  program **Update** can't touch or leak them.
- Injected as **environment variables** when the program starts (systemd
  `EnvironmentFile`), so your code just reads `os.environ["API_KEY"]` /
  `process.env.API_KEY`.
- They stay on the Pi: not synced anywhere, not returned by `GET /api/programs`,
  and deleted when the program is removed.
- Saving secrets restarts a running program so it picks up the new values.

## Updates (OTA)

Each program has one of three update modes — pick it at import time (Options →
Updates) or click the `OTA · …` chip on its card to cycle through them:

- **GitHub (default)** — LiteLayer periodically compares your installed copy
  against the repository's latest commit (`git ls-remote`). When GitHub is
  ahead, the card shows an **Update available** badge; clicking **Update** does
  `git pull --ff-only`, reinstalls declared dependencies and restarts the
  program.
- **Auto** — same check, but LiteLayer applies it for you. A background task
  runs every 6 hours; any auto-mode program whose GitHub HEAD has moved gets a
  `git pull --ff-only`, a dependency reinstall and a restart, unattended. Push
  to `main` and the Pi is running the new code by the next cycle — no clicking.
  The manual **Update** button still works if you want it sooner. Use this for
  your own programs where `main` is always deployable; stay on **GitHub** for
  anything where you want to eyeball a change before it lands.
- **Self-managed (private OTA)** — for programs that ship their own updater or
  update from somewhere other than the public repo. LiteLayer stops checking
  GitHub and hides its Update button entirely; your program is in charge of
  fetching and applying its own updates. Applying one is easy: after swapping
  its files, the program just exits — systemd (`Restart=always`) brings it back
  up running the new code.

`--ff-only` means auto-update never force-resets your clone: if you've committed
local changes on the Pi that GitHub can't fast-forward over, the pull is
skipped (logged, program left running) rather than clobbering your work.

## Managing programs

Each card offers: **Start / Stop / Restart**, **Update** (`git pull --ff-only`
+ dependency reinstall + restart), **Logs** (last lines from the unit's
journal), **Web port** (fix or set the port the web UI listens on — the LAN
link, global link and monitor kiosk all re-point immediately), and **Remove**
(stops the unit, deletes the unit file and the cloned folder — the GitHub
repository is untouched).

## Resource use — keeping the Pi cool

A program you import runs continuously, so a small inefficiency runs 24/7. On a
Raspberry Pi that shows up as high CPU and a hot SoC. This section is the
reference for building a program that idles cheaply — and for fixing one that
doesn't.

### What LiteLayer already does for you

Every program runs under a systemd unit that de-prioritises it against
LiteLayer and the OS:

```
Nice=15        # lowest CPU scheduling priority — background work
CPUWeight=20   # ~1/5 of the default share when something else wants the CPU
IOWeight=20    # same idea for disk I/O
```

This is a **soft** limit. When nothing else is busy, a program still gets the
whole CPU (nice doesn't cap, it defers). So it keeps the Pi *responsive* under
contention and stops a background app from making the UI stutter — but it does
**not** lower your temperature if the program itself is burning cycles. That
part is up to how the program is written. (LiteLayer applies this to existing
programs on its next restart, so you don't have to re-import anything.)

### Designing a program that isn't power-hungry

The single biggest win is: **an always-on program should spend almost all its
time asleep.** A few rules of thumb:

- **Never busy-wait.** A bare `while True:` with no sleep will peg a core at
  100%. Always `time.sleep()` / `await asyncio.sleep()` between iterations. A
  loop that polls something every few seconds should sleep those seconds, not
  spin and check the clock.
- **Poll as slowly as the job tolerates.** 15–60 s is plenty for most things.
  If you need to *react* faster than that, prefer a push (webhook, websocket,
  long-poll) over a tight poll — one blocked-on-read connection costs nothing;
  a 1-second poll wakes the CPU 86 400 times a day.
- **Make polls cheap.** Use conditional requests: send `If-None-Match` /
  `If-Modified-Since` and let the server answer `304 Not Modified` when nothing
  changed. A 304 is a few bytes and no work — the copybot example does exactly
  this for its heartbeat.
- **Back off on errors.** When an API is down, sleep *longer* between retries
  (e.g. 5 s → 10 s → 30 s), don't hammer it in a tight loop — that's a classic
  runaway-CPU-and-heat bug.
- **Do work only when input changed.** Cache the last result; if the new poll
  matches, skip the expensive processing entirely.
- **Prefer events over timers for files/drives.** Watch with `inotify` /
  `pyudev` instead of re-scanning a directory on a timer.
- **Web UIs: don't auto-refresh hard.** A dashboard that re-fetches every
  second keeps both the Pi *and* the viewing device warm. Fetch on an interval
  measured in seconds-to-minutes, or use server-sent events.

### Diagnosing a hot Pi

Find the culprit before changing anything:

```bash
systemd-cgtop            # live CPU/mem per unit — spot the hungry litelayer-prog-*
top -o %CPU              # per-process; press 'c' for full command lines
vcgencmd measure_temp    # current SoC temperature
journalctl -u litelayer-prog-<name> -f   # is it erroring in a tight retry loop?
```

If one program is consistently high in `systemd-cgtop`, that's the one to fix —
start with the loop that has no sleep, or the poll interval that's too tight.

### Hard-capping a runaway program

If a program genuinely needs a ceiling (a CPU-bound job you want throttled, or
one you can't fix right now), add a systemd drop-in — this is a **hard** cap
that the soft `Nice`/`CPUWeight` above deliberately isn't:

```bash
sudo systemctl edit litelayer-prog-<name>
```

```ini
[Service]
CPUQuota=40%      # never use more than 40% of one core
MemoryMax=256M    # killed and restarted if it exceeds this
```

`CPUQuota` directly limits heat, at the cost of the program running slower.
Don't set it on a program that needs bursts of full CPU to keep up — you'll
just make it fall behind. LiteLayer intentionally leaves this to you per
program rather than capping everything, because a blanket cap silently breaks
the programs that legitimately need the whole core.

## API

All endpoints require authentication except the `/apps/` proxy for public programs.

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/programs` | GET | List programs with status and links, plus monitor state |
| `/api/programs` | POST | Import — `{repo_url, name?, start_command?, web_port?, monitor_command?, token?, ota?}` |
| `/api/programs/updates` | GET | OTA check — local vs GitHub HEAD per program |
| `/api/programs/{name}/action` | POST | `{action: "start" \| "stop" \| "restart"}` |
| `/api/programs/{name}/monitor` | POST | `{on: true \| false}` — show on / clear the attached HDMI monitor |
| `/api/programs/{name}` | PUT | Edit — `{start_command?, web_port?, monitor_command?, token?, public?, ota?, clear_port?}` |
| `/api/programs/{name}/secrets` | GET / PUT | Read / replace the program's `KEY=VALUE` secrets |
| `/api/programs/{name}/update` | POST | Pull latest code, reinstall deps, restart |
| `/api/programs/{name}` | DELETE | Stop and remove the program |
| `/api/programs/{name}/logs` | GET | Journal tail (`?lines=`) |
| `/apps/{name}/…` | any | Reverse proxy to the program's web port |

## Security notes

- Only `https://github.com/…` repositories are accepted; program names are
  restricted to `a-z 0-9 . _ -`, so nothing can be smuggled into `git clone`,
  unit names or paths.
- Importing a program means **running its code on your Pi** with the same
  privileges as LiteLayer itself. Only import repositories you trust — treat it
  like the terminal.
- The `/apps/` proxy only ever connects to `127.0.0.1:<the registered port>`;
  it cannot be pointed at other hosts or unregistered ports.
- Registry lives at `/etc/litelayer/programs.json` (0600 — it can hold access
  tokens); code at `/opt/litelayer/programs/`; secrets at
  `/etc/litelayer/program-env/` (0600).
- Access tokens for private repos are passed to git as in-memory environment
  config — they never touch the clone's `.git/config`, the stored repo URL,
  process argv, or any API response. Prefer fine-grained tokens scoped to the
  one repository, read-only.
