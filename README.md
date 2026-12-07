# agent-sandbox

Claude Code as a Remote Control server (drive it from claude.ai/code or the
Claude app), in a container that is the agent's whole world:

- **One shared folder.** `./workspace` (or `AGENTBOX_WORKSPACE` in `.env`) is
  mounted at `/workspace`. You and the agent both read and write it, and files
  the agent creates are owned by you. Nothing else from your machine is visible.
- **Its own system.** Tools come from `image/Dockerfile`. The image is
  read-only at runtime; the agent's login, config and caches live in the `home`
  volume, which you never need to touch.
- **Allowlisted network.** The agent's network has no route out. Its only way
  to the internet is a proxy that allows the hosts in `policy/allowlist.txt`.
- **Fixed permissions.** `policy/managed-settings.json` is mounted read-only as
  Claude's managed settings, and only its permission rules apply. The agent
  can't widen its own permissions by editing settings in the workspace.
- **Limits.** 4 CPUs, 4 GB memory, 2048 processes, no extra privileges.
- **GPU and screen.** The AMD GPU is passed through (`/dev/dri/renderD128`,
  `/dev/kfd`). The agent has its own headless Wayland display (1920x1080, with
  Xwayland) and takes screenshots with `grim`. It never sees your desktop.

Needs rootless Docker with Compose, and a claude.ai Pro, Max, Ultra, Team or
Enterprise plan (Remote Control doesn't work with API keys). Under rootless Docker, root in the
container is your own user on the host, with no extra rights.

## Use

| Command | What it does |
| --- | --- |
| `make up` | Build the images if needed, start everything, and wait until the agent is up |
| `make login` | Sign in with your claude.ai account; run it again when the login expires |
| `make setup` | Run the agent in this terminal to answer first-run prompts; Ctrl-C hands over |
| `make status` / `make logs` | Containers and the agent's state (see below) / follow the agent's output |
| `make check` | Prove the box holds: files, network, settings, limits, GPU, display |
| `make denied` | Hosts the proxy refused, with counts |
| `make allow` | Apply edits to `policy/allowlist.txt`; restarts only the proxy, so sessions stay up |
| `make restart` / `make down` | Restart the agent / stop everything |
| `make shell` | A shell in the agent's container |

First time: `make up`, then `make login`. Claude's two first-run questions
(trust the workspace, enable Remote Control) are answered at startup; if it
ever stops at another prompt, `make setup` runs it in your terminal once.

## Health

A supervisor in the container (`image/agent-start`) tracks the agent, and the
container is `healthy` only while Remote Control is up. `make status` shows
the state:

| State | Meaning | What happens |
| --- | --- | --- |
| `starting` | Waiting for the session link | Up to 2 minutes |
| `ready` | Remote Control is up | |
| `stuck` | No session link within 2 minutes (a prompt, or a hang) | The agent is stopped and Docker restarts it |
| `needs-login` | The agent stopped and isn't logged in | It waits, without a restart loop, until `make login` |
| `exited` | The agent stopped for another reason | Docker restarts it |

Only the session link (`https://claude.ai/code?...`) counts as up, not the
intro text that also mentions claude.ai/code.

Containers come back after a reboot as long as your rootless Docker service
starts at boot (`loginctl enable-linger $USER`).

## Changing things

| To change | Edit | Then |
| --- | --- | --- |
| Allowed hosts | `policy/allowlist.txt` (`host` exact, `.host` includes subdomains) | `make allow` |
| Claude permissions | `policy/managed-settings.json` | nothing, Claude reloads it |
| Tools, Claude or Go version | `image/Dockerfile` | `make up` |
| Limits, devices, shared folder | `compose.yaml` | `make up` |

Run `make check` after any change. Besides the containment checks, it runs
the supervisor against fake agents to test each health state.
