# chrome-lease

Let several AI agents share one Chrome without closing it on each other. Each agent takes a *lease* (a "still using it" note) before it starts and drops it when it's done. When no one has held a lease for a while, Chrome is stopped to free memory. One bash script, Linux.

![Demo: two agents take leases, drop them, and the browser stops](docs/demo.gif)

*The demo shows real output of the script, but with a stand-in browser (a small script that idles) and the idle time set to 0 so it ends quickly. It was not recorded with a real Chrome.*

It grew out of the script our own AI agents use to share Chrome on a small PC with about 7 GB of memory.

## Quick start

1. Install: copy the file somewhere on your `PATH`.
   ```sh
   install -m 755 chrome-lease ~/.local/bin/chrome-lease
   ```
2. Each agent or script wraps its work:
   ```sh
   chrome-lease use my-agent     # starts Chrome if needed, takes the lease
   # ... do the browser work, close your own tabs ...
   chrome-lease done my-agent    # drops the lease
   ```
3. Let it stop Chrome by itself: run `chrome-lease idle-check` every 5 minutes, with a systemd timer (`examples/chrome-lease-idle.*`) or a cron line (`examples/crontab`).

Needs bash, coreutils, `flock` (util-linux) and `pgrep` (procps).

## Commands

| Command | What it does |
|---|---|
| `use <who>` | Take a lease. Starts the browser if it is not running. Exits non-zero (and drops the lease) if it fails to start or never becomes ready. |
| `done <who>` | Drop the lease. Exits 1 and says so if that lease does not exist. |
| `status` | Browser state and current leases (expired ones are marked). |
| `who [n]` | Last `n` log lines (default 30): who took and dropped leases, and when. |
| `idle-check` | Stop the browser if no lease is held and the idle time has passed. Made for a timer. |
| `stop [--force]` | Stop now. Refuses while leases are held unless `--force`. |
| `help`, `--version` | Usage, version. |

`<who>` is letters, digits, `.`, `_`, `-`; it must start with a letter or digit and be at most 64 characters. Anything else (such as `../x` or `a/b`) is rejected with exit code 2.

## Settings

Set them as environment variables, or in `${XDG_CONFIG_HOME:-~/.config}/chrome-lease/config` (a plain shell file of `NAME=value` lines; it is sourced, so only put your own content in it). The environment wins over the file.

| Setting | Default | Meaning |
|---|---|---|
| `CHROME_LEASE_IDLE_MIN` | `10` | Minutes with no lease before `idle-check` stops the browser. |
| `CHROME_LEASE_EXPIRY_MIN` | `180` | A lease older than this is treated as forgotten and ignored. |
| `CHROME_LEASE_STATE_DIR` | `${XDG_STATE_HOME:-~/.local/state}/chrome-lease` | Leases, log, lock, pid file. |
| `CHROME_LEASE_BROWSER` | first of `google-chrome`, `google-chrome-stable`, `chromium`, `chromium-browser`, `chrome` | Browser to launch in the built-in mode. |
| `CHROME_LEASE_ARGS` | empty | Arguments for it, split on spaces. |
| `CHROME_LEASE_START` | unset | Your own start command. Switches to custom mode (needs the next two). |
| `CHROME_LEASE_STOP` | unset | Your own stop command (custom mode). |
| `CHROME_LEASE_RUNNING` | unset | Command that exits 0 while the browser runs (custom mode). |
| `CHROME_LEASE_READY` | unset | Optional command that exits 0 once the browser is ready to use. |
| `CHROME_LEASE_READY_TIMEOUT` | `45` | Seconds to wait for the ready command. |

Two modes:

- **Built-in (default).** `use` launches the browser itself, remembers its process id, and `idle-check`/`stop` stop only that process. If a browser with the same name was already open when you called `use` (you started it, not chrome-lease), chrome-lease takes the lease but leaves that browser alone: `idle-check` and `stop` never stop it.
- **Custom.** Give start, stop and running commands, for example for a systemd user service (`examples/systemd-browser.config`). chrome-lease then treats whatever those commands control as its own and stops it when idle.

## How it works

1. `use` takes a lock, writes a small file `<who>` in the state directory, and checks whether the browser runs.
2. If it does not, it starts it, waits for it to stay up (and for `CHROME_LEASE_READY` if set), and records its process id with its start time.
3. `done` deletes that file and notes the time.
4. `idle-check` (run by your timer) takes the same lock. If the browser is ours, no unexpired lease exists, and the last release or start was at least `CHROME_LEASE_IDLE_MIN` minutes ago, it stops the browser.
5. Because `use`, `done`, `idle-check` and `stop` all share one lock, a `use` can never slip in half way through an idle stop.
6. A pid is only trusted if its start time matches the one recorded, so a reused process id is never killed by mistake.

## Telling an AI agent to use it

Paste `examples/agent-instructions.md` into the agent's instructions.

## Limits

- **Cooperative only.** It does not stop anyone from opening Chrome without a lease. It only works if every agent asks first.
- **Stopping Chrome closes every tab and window** it has open. Agents should close what they opened and drop the lease when finished. If you do not want that, raise `CHROME_LEASE_IDLE_MIN`.
- A lease held by an agent that crashed keeps Chrome alive until it expires (default 3 hours) or someone runs `chrome-lease done <who>`.
- Linux only. It uses `/proc`, `flock` and `pgrep`; it has not been tried on macOS or Windows.
- The automated tests use a stand-in browser. Real Google Chrome was checked once by hand on Linux, in headless mode with its own profile: start, two leases, refused stop, idle stop. A normal Chrome window, Chromium and the systemd and cron examples have not been tested.
- In built-in mode, any other running process named like your browser (for example a headless test Chrome) counts as "already open". Then `use` takes the lease but does not start a second browser.
- The commands you give in custom mode are run as written with `bash -c`.
- Only one browser instance is managed per state directory. To manage several, use different `CHROME_LEASE_STATE_DIR` values.

## Tests

```sh
bash test/run.sh
```

It uses a stand-in browser and a scratch folder (`${TMPDIR:-/tmp}/chrome-lease-test` by default; set `CHROME_LEASE_TEST_TMP` to change it), and runs `shellcheck` too if you have it.

## Built by Tariq

More of what we build: <https://builtbytariq.com> · hello@builtbytariq.com

Licence: MIT, see `LICENSE`.
