# sbx-frodo

Runs Claude Code in a Docker sandbox (`sbx`) as a Remote Control server, so you
can drive it from claude.ai or the Claude app. systemd keeps it running.

| Path | What it is |
| --- | --- |
| `sbxenv.yaml` | Sandbox definition: resources, kits, the `claude remote-control` command |
| `kits/network/spec.yaml` | Outbound network allowlist for the sandbox |
| `workspace/` | Mounted into the sandbox; `workspace/.claude/settings.json` holds the agent's permissions |
| `systemd/sbx-claude.service.in` | systemd unit template (rendered by `install.sh`) |
| `install.sh` | Installs the agent as a systemd user service |
| `auth.sh` | Interactive Claude login inside the sandbox |

## Requirements

- Linux with systemd, `sbx` on your `PATH`, and Docker usable by your user
- A claude.ai Pro, Max, Ultra, Team or Enterprise plan (Remote Control doesn't work with API keys)

## Install

1. **Log in once, interactively.** Remote Control needs a full claude.ai login:

   ```bash
   ./auth.sh
   ```

2. **Do one interactive run.** On its first start, Claude asks you to trust the
   workspace and to confirm Remote Control (`Enable Remote Control? (y/n)`).
   systemd has no terminal to answer those questions, so answer them once by hand,
   check that the session appears at claude.ai/code, then stop it with Ctrl-C:

   ```bash
   sbx env run
   ```

3. **Install the service:**

   ```bash
   ./install.sh
   ```

   This writes `~/.config/systemd/user/sbx-claude.service`, enables and starts it,
   and turns on lingering so the service keeps running after you log out and
   starts at boot. Use `./install.sh --no-start` to install without starting.

## Run it

```bash
systemctl --user status sbx-claude
```
```bash
journalctl --user -u sbx-claude -f
```
```bash
systemctl --user restart sbx-claude
```

systemd restarts the agent 10 seconds after it exits. After 5 failures in
5 minutes it stops trying and marks the service `failed`; this is usually an
expired login. Check the journal, fix the cause, then run:

```bash
systemctl --user reset-failed sbx-claude
```
```bash
systemctl --user start sbx-claude
```

## Renewing the login

The service can't log in by itself. Remote Control only accepts a full claude.ai
login, which needs a browser once. Long-lived `claude setup-token` tokens
(`CLAUDE_CODE_OAUTH_TOKEN`) and API keys are rejected by Remote Control.

When the login expires the service starts failing. To renew it:

```bash
systemctl --user stop sbx-claude
```
```bash
./auth.sh
```
```bash
systemctl --user start sbx-claude
```

If the login shows a link or code instead of opening a browser, you can run it
over SSH and finish signing in from a browser on another machine.

## Environment file

`install.sh` creates `~/.config/sbx-claude/env` (mode 600). The service loads
it as `KEY=value` lines. Keep secrets there, not in this repo. Don't put
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` or `CLAUDE_CODE_OAUTH_TOKEN` in it:
these override the claude.ai login, and Remote Control refuses to start with them.

## Uninstall

```bash
./install.sh --uninstall
```

This leaves `~/.config/sbx-claude/env` and lingering in place.
