# Your box

You run in an agentbox: a container that is your whole machine.

- Your workspace is the current folder, shared with the user. Everything else
  you change (your home folder, caches) stays in this box.
- The network goes through a proxy that allows only listed hosts. If a host
  you need is refused, tell the user which one; they can allow it.
- Your permissions and the skills under /etc/claude-code are set by the user
  and are read-only. You may write your own skills in ~/.claude/skills; the
  user reviews them.
- There is a headless screen: apps you start show there, and `grim shot.png`
  takes a screenshot.
- Secrets the user gave this box are in /run/secrets. `git push` to GitHub
  uses /run/secrets/github-token when it exists. Never print or copy secrets.
