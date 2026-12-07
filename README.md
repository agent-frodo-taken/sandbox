# sbx-frodo

Runs Claude Code in a Docker sandbox (`sbx`) as a Remote Control server, so you
can drive it from claude.ai or the Claude app. `sbxctl` runs the sandbox as a
systemd user service and handles login and config reloads.

| Path | What it is |
| --- | --- |
| `sbxenv.yaml` | Sandbox definition: resources, kits, the `claude remote-control` command |
| `kits/network/spec.yaml` | Outbound network allowlist for the sandbox |
| `workspace/` | Mounted into the sandbox; `workspace/.claude/settings.json` holds the agent's permissions |
| `cmd/sbxctl/` | Source of `sbxctl` (Go). The systemd unit template is embedded in the binary. |

## How sbxctl finds the environment

`sbxctl` works on the folder you run it in, or the folder given with `-C`. That
folder must hold an `sbxenv.yaml`, and `sbx env run` is run from it. Everything
else comes from that file:

- **Service name:** `sbxctl-<name>` (for this repo, `sbxctl-sbx-frodo`)
- **Settings files checked by `reload`:** `<workspace>/.claude/settings.json` and `settings.local.json`
- **Sandbox definition:** `sbxenv.yaml` and its local `kits[].source` folders

So one `sbxctl` binary can manage any number of environments, each with its own
service.

## Requirements

- Linux with systemd, `sbx` on your `PATH`, and Docker usable by your user
- Go 1.24+ to build `sbxctl`
- A claude.ai Pro, Max, Ultra, Team or Enterprise plan (Remote Control doesn't work with API keys)

## Install

```bash
make build
```
```bash
./bin/sbxctl install --no-start
```
```bash
sbxctl login
```

`install` copies the binary to `~/.local/bin/sbxctl` (the service runs it from
there), writes `~/.config/systemd/user/sbxctl-<name>.service`, enables it, and
turns on lingering so the service keeps running after you log out and starts at
boot. `login` signs you in, checks that the login worked, then starts the
service. To run `sbxctl` by name, `~/.local/bin` must be on your `PATH`.

To use `sbxctl` on another machine, copy `bin/sbxctl` there and run
`sbxctl install` in the environment's folder. It needs no other files.

**The first run asks two questions.** Claude asks you to trust the workspace and
to confirm Remote Control, and the service has no terminal to answer them. If
`login` reports that the agent didn't come up, run:

```bash
sbxctl setup
```

This stops the service and runs the agent in your terminal. Answer the prompts,
check that the session shows up at claude.ai/code, then press Ctrl-C. The
service takes over. You only need to do this once.

## Day to day

Run these in the environment's folder, or add `-C <folder>`:

| Command | What it does |
| --- | --- |
| `sbxctl status` | Service status |
| `sbxctl logs` | Follow the log |
| `sbxctl reload` | Apply config changes (see below) |
| `sbxctl restart` | Recreate the sandbox |
| `sbxctl stop` / `start` | Stop or start the service |
| `sbxctl login` | Log in again when the login expires |
| `sbxctl unit` | Print the systemd unit it would install |
| `sbxctl uninstall` | Remove the service |

`start`, `restart`, `login` and `reload` wait until the agent is actually up.
The service only counts as started once Remote Control prints its
`claude.ai/code` session link. If that doesn't happen within 2 minutes, for
example because Claude is waiting at a login or first-run prompt, systemd kills
it, and the command fails and shows the last log lines. A stuck agent never
looks like a healthy one.

If the agent dies, systemd restarts it after 10 seconds. After 5 failures in
5 minutes the service stops and is marked `failed`; this is usually an expired
login, so run `sbxctl login`.

## Changing configuration

Edit the files, then run:

```bash
sbxctl reload
```

`reload` decides how much to restart:

- **Claude permissions** (`workspace/.claude/settings.json`): nothing is
  restarted. Claude watches its settings files and applies permission changes to
  running sessions. `reload` only checks that the file is valid JSON, because
  Claude ignores a settings file it can't parse.
- **Sandbox config** (`sbxenv.yaml`, local kits, or the env file): the sandbox
  is recreated. Open Remote Control sessions disconnect; they aren't archived and
  can be resumed from claude.ai.
- **A new sbxctl version** with a changed unit: the unit is rewritten and the
  service restarted. Run `install` again first to copy the new binary into place.

`sbxctl reload --force` always restarts.

## Login

The service can't log in by itself. Remote Control only accepts a full claude.ai
login, which needs a browser once. Long-lived `claude setup-token` tokens
(`CLAUDE_CODE_OAUTH_TOKEN`) and API keys are rejected by Remote Control. The
login doesn't extend with use, so when it expires, run `sbxctl login` again.
If the login shows a link or code instead of opening a browser, you can run it
over SSH and finish signing in from a browser on another machine.

## Settings

The service reads `~/.config/sbxctl/<name>.env` (mode 600) as `KEY=value`
lines. Keep secrets there, not in this repo. Don't put `ANTHROPIC_API_KEY`,
`ANTHROPIC_AUTH_TOKEN` or `CLAUDE_CODE_OAUTH_TOKEN` in it: these override the
claude.ai login, and Remote Control refuses to start with them.

These variables change how the service runs the agent:

| Variable | Default | Meaning |
| --- | --- | --- |
| `SBXCTL_READY_PATTERN` | `claude.ai/code` | Log text that marks the agent as up. Empty means "up as soon as it starts" (no hang detection). |
| `SBXCTL_USE_PTY` | `0` | `1` runs `sbx` under a pseudo-terminal, for if it refuses to run without one. |

To change the 2-minute start timeout, run `systemctl --user edit sbxctl-<name>`
and set `TimeoutStartSec=` under `[Service]`.

## Development

```bash
make test
```
