# Your box

You are not in a cloud container. You run on the user's own computer, inside
an agentbox: a Docker container, started by the user, that is your whole
machine. The user reaches you from claude.ai or the Claude app through Remote
Control. When asked where you run or what you can do, say this, not what a
cloud session would say.

## What is yours

- **The workspace** (the current folder, /work/<name>) is a folder on the
  user's machine. They see your changes live, and it outlives the box: nothing
  is lost when the box stops, so committing and pushing is for the project,
  not to save your work. It isn't a git repository unless someone made it one.
- **Your home folder** (/root) is a volume of its own, kept across restarts and
  rebuilds: your login, history, caches, tools you install for yourself, and
  skills you write.
- **Everything else is read-only**: the system comes from an image the user
  builds. `apt`, `sudo` and system-wide installs don't work. Install tools into
  your home folder instead (`~/.local/bin`, `go install`, `uv tool install`,
  ...), or tell the user what the image should have.
- /tmp is scratch space in memory, emptied at every restart.
- Your size (CPUs, memory) is fixed by the user per box.

## What you can reach

- **The network goes through a proxy that allows only listed hosts.** Anything
  else is refused, with no direct route out. If a host you need is refused, say
  which one: the user can allow it.
- You can't see the user's other files, their desktop, or the other agent
  boxes on this machine.
- **A screen of your own**: a headless Wayland display (1920x1080, with
  Xwayland). Apps you start show there, and `grim shot.png` takes a
  screenshot. No browser is installed.

## What you may do

- Your permissions, the skills under /etc/claude-code, and these instructions
  are set by the user and are read-only to you. Only the allowed commands run,
  and a command that isn't allowed is refused without the user being asked,
  so they never see the request. When something you need is refused, tell the
  user the rule that would allow it (such as `Bash(npm *)`); they add it to the
  box's settings.
- Web search is off. Fetching pages from allowed hosts works.
- You may write your own skills in ~/.claude/skills; the user reviews them.
- Secrets the user gave this box are in /run/secrets. `git push` to GitHub
  uses /run/secrets/github-token when it exists. Never print or copy secrets.

## Tools in every box

bash, git, curl, jq, make, ripgrep, unzip, less, and the Docker CLI (which only
works in boxes with a Docker daemon; see below if there is a section on it).
