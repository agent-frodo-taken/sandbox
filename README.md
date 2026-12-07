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
  agent's network has no route out; the proxy allows only the hosts in its
  layers' allowlists. Instances can't reach each other.
- **Fixed permissions, skills and instructions.** Claude's managed settings,
  `CLAUDE.md`, rules and skills are mounted read-only, and only their
  permission rules apply. The agent can't widen its permissions or change the
  skills you gave it. It can write skills of its own, which `./box skills`
  tracks.
- **Its own size.** CPUs, memory and GPU per instance; 4096 processes; no
  extra privileges.
- **A screen.** Every agent has its own headless Wayland display (1920x1080,
  with Xwayland) and takes screenshots with `grim`. It never sees your desktop.
- **Docker, optionally.** With the `docker` profile an agent gets a private
  Docker daemon to build and run containers, not yours (see Docker).
- **It knows all this.** The box's `CLAUDE.md` tells the agent that it runs on
  your machine, what persists, what it can reach and what it can't do, so it
  doesn't take itself for a temporary cloud session.

In claude.ai each instance appears under its name, as a separate environment.

Needs rootless Docker with Compose, Python 3.11 or newer, rsync and git, and a
claude.ai Pro, Max, Ultra, Team or Enterprise plan (Remote Control doesn't work
with API keys). Under rootless Docker, root in a container is your own user on
the host, with no extra rights.

## Instances

`instances.conf` lists them, one per line:

```
# name        type     cpus  memory  gpu  profiles
go-1          golang   4     6g      no   docker
py-1          python   2     4g      no   docker
godot-1       godot    4     8g      yes  -
```

`profiles` is optional: a comma-separated list of folders in `profiles/`, such
as `review,docs`, or `-` for none (see Layers).

To add one, add a line and run `./box up <name>`, then `./box login <name>`.
Each instance signs in separately, so instances share nothing.

The name owns the instance's disks: as long as a name stays the same, it keeps
its workspace and login, even after its line is removed and added back.
`./box status` lists leftovers whose line is gone; `./box rm <name>` deletes
the home volume and Docker volume (the workspace folder is always kept).

## Commands

| Command | What it does |
| --- | --- |
| `./box up [name...]` | Build what changed, start, and wait until each agent is up |
| `./box status` | Every instance with its size, profiles and state |
| `./box login <name>` | Sign in with your claude.ai account; again when the login expires |
| `./box apply [name...]` | Hand edits to the layers to running instances; sessions stay up |
| `./box skills [name...]` | Managed skills, and the ones each agent wrote, with what changed since you last looked |
| `./box secret <name> [key] [--rm]` | Set a secret (asks for the value), list an instance's secrets, or remove one |
| `./box logs <name>` / `./box shell <name>` | Follow the agent's output / a shell in its container |
| `./box config <name>` | The final compose configuration, and the layer each assembled file came from |
| `./box denied <name>` | Hosts the instance's proxy refused, with counts |
| `./box check [name...]` | Prove each box holds (see Testing) |
| `./box vendor [--update]` | Fetch the skills and rules in `vendor.conf`, or move them to the newest upstream commits |
| `./box build [type...]` | Rebuild images from scratch for a new Claude Code or OS updates; `./box up` then moves instances onto them |
| `./box down [name...]` | Stop instances; workspaces, homes and logins are kept |
| `./box rm <name>` | Delete an instance's containers and volumes (asks first) |

Commands that take names act on every instance when given none.
`./box <command> --help` says more.

## Layers

What an instance gets, besides its type's image, comes from layers. Later
layers win:

| Layer | For |
| --- | --- |
| `base/` | Every instance |
| `types/<type>/` | Instances of that type |
| `profiles/<profile>/` | Instances that list the profile in `instances.conf`, in the order listed |
| `instances/<name>/` | One instance |

Every layer is a folder with any of these:

| Path | Becomes | Combined how |
| --- | --- | --- |
| `claude/settings.json` | Claude's managed settings: permissions, model, status line, ... | Merged; permission lists add up |
| `claude/CLAUDE.md` | Instructions | Appended, base first |
| `claude/rules/<rule>.md` | Always-on rules | A later layer's file of the same name replaces it |
| `claude/skills/<skill>/` | Skills, each a folder with `SKILL.md` | Same |
| `shell/<file>.sh` | Terminal settings: prompt, aliases, environment, `PATH` | Same; loaded in name order |
| `home/` | Starting files for the home folder, like `home/.gitconfig` | Same |
| `allowlist.txt` | Hosts the proxy allows (`host` exact, `.host` includes subdomains) | Added up |
| `compose.yaml` | Extra Compose configuration: services, mounts, environment | Merged by Compose, in layer order |
| `check.sh` | Extra checks for `./box check`, in `check.sh`'s format | Run in layer order |

`./box` assembles them into `.state/<name>/` and mounts the result read-only:
the Claude files at `/etc/claude-code` (Claude's managed location), the shell
and home files at `/etc/agentbox/instance`. `./box config <name>` lists every
assembled file with the layer it came from, and which ones a later layer
replaced. A symlink in a layer works too, for example to a skill in your own
`~/.claude/skills`: the box gets a copy of the files, never the link.

**Terminal settings** apply everywhere in the box: `./box shell`, plain
`bash -c`, and Claude's Bash tool, which loads `~/.bashrc` (the box adds the
line that loads them). The base layer sets a prompt that names the box.

**Home files** are starting points. They're copied into the home at every start
and by `./box apply`, but only where no file of that name exists, so the
agent's changes (and yours) are kept. To get the layer's version back, delete
the file in the box.

To add a profile, make a folder in `profiles/` and add its name to an
instance's line. For one instance only, make `instances/<name>/`.

## Types

A type is a folder in `types/`, which is also its layer:

| File | What it is |
| --- | --- |
| `Dockerfile` | `FROM agentbox-base`, plus the type's tools |
| `check.sh` | Checks that the tools work, run by `./box check` |
| `claude/CLAUDE.md` | Tells the agent what tools it has |
| `allowlist.txt`, `claude/`, ... | Its layer (see above) |

To add a type, copy a folder and edit it.

## Skills

Every instance has [ponytail](https://github.com/DietrichGebert/ponytail)
(always on, as a rule, plus its `/ponytail-*` skills) and
[grill-me](https://github.com/mattpocock/skills) (`/grill-me`). They're listed
in `vendor.conf` at a pinned commit and copied into `base/claude/`, so what
runs is what you reviewed. To update them, run `./box vendor --update`, read
the diff, then `./box apply`. To add one, add lines to `vendor.conf` and run
`./box vendor`. Licenses are in `licenses/`.

Ponytail runs without its hooks (they need Node, and only managed hooks run in
a box). It's always on through its rule; `/ponytail lite|full|ultra` changes
the level for a session, and its status line and task board aren't installed.

**Skills the agent writes.** An agent may write its own skills in
`~/.claude/skills` (kept in its home volume) or in a project's
`.claude/skills` in its workspace. `./box skills` lists them next to the
managed ones and marks what's new, changed or removed since you last ran it.
A managed skill wins over an agent's skill of the same name, and the list says
so.

## Docker

The `docker` profile (`profiles/docker/`) gives an instance a private Docker
daemon: a `docker:dind` sidecar, `docker`, in the instance's own Compose
project. The agent gets `docker`, `docker compose` and `docker buildx` (the
CLI is in every image; only this profile gives it a daemon) and the permission
`Bash(docker *)`. go-1 and py-1 have it; add `docker` to any instance's
profiles for the same.

- **It isn't your Docker.** The agent sees only its own images and containers,
  kept in the volume `agentbox-<name>-docker`. Your host's Docker socket is
  never mounted: that would let the agent mount your home folder and step
  around the proxy.
- **It isn't privileged.** It has every capability and no seccomp filter,
  which it needs to run containers. Under rootless Docker that is root in your
  own user namespace, no more than your user's rights. It gets none of the
  host's devices (sound, camera, GPU, kvm), so its containers can't either,
  and `docker run --privileged` doesn't work inside it. It mounts only the
  workspace (at the same path as the agent, so bind mounts of `/work/<name>`
  work) and a socket it shares with the agent.
- **Same network rules.** It sits only on the instance's inner network. Its
  pulls go through the proxy (the profile allows Docker Hub). Containers it
  runs and `docker build` steps get the proxy from `~/.docker/config.json`,
  through a forwarder at `10.213.0.1:3128` inside the daemon, since Docker's
  DNS doesn't nest. Package hosts used in Dockerfiles, such as Debian's or
  Alpine's, need adding to an allowlist.
- **Its size** is the instance's CPUs and memory again, for its containers,
  on top of the agent's own.
- Ports that containers publish are at `docker:<port>` for the agent;
  testcontainers works through `TESTCONTAINERS_HOST_OVERRIDE`.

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
| `needs login` | The agent stopped and isn't logged in | It waits, without a restart loop, until `./box login` |
| `exited` | The agent stopped for another reason | Docker restarts it |

Only the session link (`https://claude.ai/code?...`) counts as up, not the
intro text that also mentions claude.ai/code. Claude's first-run questions
(trust the workspace, enable Remote Control) are answered at startup.

Instances come back after a reboot as long as rootless Docker starts at boot
(`loginctl enable-linger $USER`).

## Changing things

| To change | Edit | Then |
| --- | --- | --- |
| Instances, sizes, GPU, profiles | `instances.conf` | `./box up` |
| Allowed hosts, permissions, skills, rules, `CLAUDE.md`, shell, home files | A layer (see Layers); `vendor.conf` for upstream skills | `./box apply` |
| Services, mounts, environment | A layer's `compose.yaml` | `./box up` |
| A secret | `./box secret <name> <key>` | nothing |
| Tools | `types/<type>/Dockerfile` (or `base/Dockerfile` for all; `dockerd/` for the Docker daemon) | `./box up` |

## Testing

`./box check [name...]` runs, for each instance, a fresh container with the
instance's exact configuration, and prints a line per area with the failures
spelled out:

- **Files:** the host home and other workspaces are invisible, only the
  expected folders are mounted, system files are read-only, and files the
  agent writes are yours on the host
- **Claude settings, skills and rules:** exactly the assembled ones, read-only;
  the agent can still write its own skills
- **Terminal:** the shell settings load in `bash -c`, interactive shells and
  Claude's Bash tool, without errors
- **Home files:** in place, and the agent's changes are kept
- **Secrets:** read-only; git has GitHub credentials exactly when the instance
  has a `github-token`
- **Network:** every allowed host connects through the proxy, `example.org` is
  refused, and direct connections go nowhere
- **Isolation:** the instance can't reach any other running instance
- **Privileges and limits:** CPU, memory and process limits match
  `instances.conf`, and mounting fails
- **GPU:** usable with gpu=yes, absent with gpu=no
- **Display, health and tools:** screenshots work; each supervisor state
  against fake agents; Claude and the type's tools run
- **Docker** (docker profile): the private daemon answers, pulls, builds and
  containers go through the proxy and are refused elsewhere, workspace bind
  mounts work, and published ports are at `docker:<port>`
