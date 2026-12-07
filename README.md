# agent-sandbox

Runs Claude Code agents as Remote Control servers that you drive from
claude.ai/code or the Claude app. Each agent is an **instance** with its own
**type** (golang, python, godot) and machine size, in a container that is its
whole world:

- **One shared folder.** `workspaces/<name>/` is mounted at `/work/<name>`. You
  and the agent both read and write it, and files the agent creates are owned
  by you. Nothing else from your machine is visible, including other
  instances' workspaces.
- **Its own system and disk.** Tools come from its type's image, which is
  read-only at runtime. Its login, config and caches live in the volume
  `agentbox-<name>-home`, kept across restarts and rebuilds.
- **Allowlisted network.** Each instance has its own networks and proxy. The
  agent's network has no route out; the proxy allows only the base hosts plus
  its type's. Instances can't reach each other.
- **Fixed permissions, skills and instructions.** Each instance's managed
  Claude folder (settings, `CLAUDE.md`, rules and skills, from base plus its
  type) is mounted read-only, and only its permission rules apply. The agent
  can't widen its own permissions or change the skills you gave it. It can
  write skills of its own, which `./box skills` tracks.
- **Its own size.** CPUs, memory and GPU per instance; 4096 processes; no
  extra privileges.
- **A screen.** Every agent has its own headless Wayland display (1920x1080,
  with Xwayland) and takes screenshots with `grim`. It never sees your desktop.

In claude.ai each instance appears under its name, as a separate environment.

Needs rootless Docker with Compose, and a claude.ai Pro, Max, Ultra, Team or
Enterprise plan (Remote Control doesn't work with API keys). Under rootless
Docker, root in a container is your own user on the host, with no extra rights.

## Instances

`instances.conf` lists them, one per line:

```
# name        type     cpus  memory  gpu
go-1          golang   4     6g      no
py-1          python   2     4g      no
godot-1       godot    4     8g      yes
```

To add one, add a line and run `./box up <name>`, then `./box login <name>`.
Each instance signs in separately, so instances share nothing.

The name owns the instance's disks: as long as a name stays the same, it keeps
its workspace and login, even after its line is removed and added back.
`./box status` lists leftovers whose line is gone; `./box rm <name>` deletes
the home volume (the workspace folder is always kept).

## Commands

| Command | What it does |
| --- | --- |
| `./box up [name...]` | Build images if needed, start, and wait until each agent is up |
| `./box status` | Every instance with its type, size and state |
| `./box login <name>` | Sign in with your claude.ai account; again when the login expires |
| `./box logs <name>` / `./box shell <name>` | Follow the agent's output / a shell in its container |
| `./box config <name>` | Print the instance's final compose configuration, with every value filled in, and where each managed file came from |
| `./box allow [name...]` | Apply edits to allowlists, settings, skills and rules; restarts only the proxy, sessions stay up |
| `./box skills [name...]` | Managed skills and where each came from, plus the skills each agent wrote, with what changed since you last looked |
| `./box secret <name> [key [--rm]]` | Set a secret (prompts for it), list an instance's secrets, or delete one |
| `./box vendor [--update]` | Fetch the skills and rules in `vendor.conf` again, or move them to the newest upstream commits |
| `./box denied <name>` | Hosts the instance's proxy refused, with counts |
| `./box check [name...]` | Prove each box holds (see Testing) |
| `./box build [type...]` | Rebuild images from scratch for a new Claude Code or OS updates; `./box up` then moves instances onto them |
| `./box down [name...]` | Stop instances; disks and logins are kept |
| `./box rm <name>` | Delete an instance's containers and home volume (asks first) |
| `./box setup <name>` | Run the agent in your terminal, if it ever stops at a prompt |

Commands that take names act on every instance when given none.

## Types

A type is a folder in `types/`:

| File | What it is |
| --- | --- |
| `Dockerfile` | `FROM agentbox-base`, plus the type's tools |
| `allowlist.txt` | Hosts the type needs, on top of `base/allowlist.txt` |
| `claude/` | Claude settings, `CLAUDE.md`, rules and skills, on top of `base/claude/` (see below) |
| `check.sh` | Checks that the tools work, run by `./box check` |

To add a type, copy a folder and edit it.

## Skills, rules and instructions

`base/claude/` (every instance) and `types/<type>/claude/` (that type's
instances) hold what Claude gets at `/etc/claude-code`, its managed location:

| Path | What it is | Combined how |
| --- | --- | --- |
| `settings.json` | Permissions and other settings | Merged; permission lists add up |
| `CLAUDE.md` | Instructions | Base first, then the type's |
| `rules/<rule>.md` | Always-on rules | A type's rule replaces the base one of the same name |
| `skills/<skill>/` | Skills, each a folder with `SKILL.md` | A type's skill replaces the base one of the same name |

Every instance has [ponytail](https://github.com/DietrichGebert/ponytail)
(always on, as a rule, plus its `/ponytail-*` skills) and
[grill-me](https://github.com/mattpocock/skills) (`/grill-me`). They're
listed in `vendor.conf` at a pinned commit and copied into `base/claude/`, so
what runs is what you reviewed. To update them, run `./box vendor --update`,
read the diff, then `./box allow`. To add one, add lines to `vendor.conf` and
run `./box vendor`. Licenses are in `licenses/`.

Ponytail runs without its hooks (they need Node, and only managed hooks run in
a box). It's always on through its rule; `/ponytail lite|full|ultra` changes
the level for a session, and its status line and task board aren't installed.

A skill of your own goes straight into a `skills/` folder. A symlink works too
(for example to a skill in your `~/.claude/skills`): the box gets a copy of the
files, never the link.

**Skills the agent writes.** An agent may write its own skills in
`~/.claude/skills` (kept in its home volume) or in a project's
`.claude/skills` in its workspace. `./box skills` lists them next to the
managed ones and marks what's new, changed or removed since you last ran it.
A managed skill wins over an agent's skill of the same name, and the list says
so.

## Secrets

`./box secret <name> github-token` stores a token for one instance in
`~/.config/agentbox/secrets/<name>/` (mode 700, outside the repo), mounted
read-only at `/run/secrets`. Git uses it for `https://github.com`, so the agent
can push. Use a fine-grained token limited to the repositories that instance
works on: anything the agent can use, it can read. Changes take effect without
a restart. The agent commits as `<name> (agentbox)` until it, or you, sets
another git identity.

## Health

A supervisor in each container (`base/agent-start`) tracks the agent, and the
container is `healthy` only while Remote Control is up. `./box status` shows
the state:

| State | Meaning | What happens |
| --- | --- | --- |
| `starting` | Waiting for the session link | Up to 2 minutes |
| `ready` | Remote Control is up | |
| `stuck` | No session link within 2 minutes | The agent is stopped and Docker restarts it |
| `needs-login` | The agent stopped and isn't logged in | It waits, without a restart loop, until `./box login` |
| `exited` | The agent stopped for another reason | Docker restarts it |

Only the session link (`https://claude.ai/code?...`) counts as up, not the
intro text that also mentions claude.ai/code. Claude's first-run questions
(trust the workspace, enable Remote Control) are answered at startup.

Instances come back after a reboot as long as rootless Docker starts at boot
(`loginctl enable-linger $USER`).

## Changing things

| To change | Edit | Then |
| --- | --- | --- |
| Instances, sizes, GPU | `instances.conf` | `./box up` |
| Allowed hosts | `base/allowlist.txt` or `types/<type>/allowlist.txt` (`host` exact, `.host` includes subdomains) | `./box allow` |
| Claude permissions | `base/claude/settings.json` or `types/<type>/claude/settings.json` | `./box allow` |
| Skills, rules, `CLAUDE.md` | `base/claude/` or `types/<type>/claude/`; `vendor.conf` for upstream ones | `./box allow` |
| A secret | `./box secret <name> <key>` | nothing |
| Tools | `types/<type>/Dockerfile` (or `base/Dockerfile` for all) | `./box up` |

## Testing

`./box check [name...]` runs, for each instance, a fresh container with the
instance's exact configuration and checks:

- **Files:** the host home and other workspaces are invisible, only the
  expected folders are mounted, system files and settings are read-only, and
  files the agent writes are yours on the host
- **Skills:** every managed skill and rule and `CLAUDE.md` are installed and
  read-only, and the agent can still write its own skills
- **Secrets:** read-only; git has GitHub credentials exactly when the
  instance has a `github-token`
- **Network:** every allowed host connects through the proxy, `example.org` is
  refused, and direct connections go nowhere
- **Isolation:** the instance can't reach any other running instance
- **Limits:** CPU, memory and process limits match `instances.conf`, and
  mounting fails
- **GPU:** usable with gpu=yes, absent with gpu=no
- **Display and tools:** screenshots work, Claude runs, and the type's tools run
- **Health:** each supervisor state, against fake agents
