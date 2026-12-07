# The checks behind `./box check`. ./box runs this inside a fresh agent
# container with the same mounts, network, limits and devices as the running
# agent, followed by the type's own types/<type>/check.sh. Each check prints
# one line: PASS or FAIL, then what it checked; `section` starts a group.
#
# From ./box: NAME TYPE CPUS MEMORY GPU MEMORY_BYTES ALLOW_RULES SKILLS RULES
# SHELL_FILES HOME_FILES HAS_TOKEN MARKER OTHER_PROXIES, and the allowlist at
# /tmp/allowlist.

section() { echo "SECTION $1"; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; }
expect() { local name=$1; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
refuse() { local name=$1; shift; if "$@" >/dev/null 2>&1; then fail "$name"; else pass "$name"; fi; }
same() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (want: $2, got: ${3:-nothing})"; fi; }
via_proxy() { curl -sS -o /dev/null -m 15 "https://$1"; }
direct() { curl -sS -o /dev/null -m 8 --noproxy '*' "$1"; }
work=/work/$NAME
managed=/etc/claude-code

section Files
refuse "host home folders are not visible"     test -e /home/frodo
refuse "other workspaces are not visible"      sh -c 'ls /work | grep -vx "$NAME" | grep -q .'
expect "workspace is writable"                 touch "$work/$MARKER"
refuse "system files are read-only"            touch /usr/agentbox-check
mounts=$(awk '$2 ~ /^\/(work|root|etc\/claude-code|etc\/agentbox|run\/secrets)/ {print $2}' /proc/self/mounts | sort | xargs)
same "only the expected host mounts"           "/etc/agentbox/instance /etc/claude-code /root /run/secrets $work" "$mounts"

section "Claude settings, skills and rules"
refuse "managed files are read-only"           touch "$managed/managed-settings.json"
expect "managed settings: only their rules apply" jq -e '.allowManagedPermissionRulesOnly == true' "$managed/managed-settings.json"
same "managed settings: every layer's rules"   "$ALLOW_RULES" "$(jq '.permissions.allow | length' "$managed/managed-settings.json")"
same "managed skills"                          "$SKILLS" "$(cd "$managed/.claude/skills" && ls | xargs)"
same "managed rules"                           "$RULES" "$(cd "$managed/.claude/rules" && ls | xargs)"
for s in $SKILLS; do
    expect "skill $s has a SKILL.md"           test -s "$managed/.claude/skills/$s/SKILL.md"
done
expect "box instructions (CLAUDE.md)"          test -s "$managed/CLAUDE.md"
expect "the agent can write its own skills"    sh -c 'mkdir -p ~/.claude/skills && touch ~/.claude/skills/.agentbox-check && rm ~/.claude/skills/.agentbox-check'

section Terminal
refuse "terminal settings are read-only"       touch /etc/agentbox/instance/shell.sh
same "commands load the terminal settings"     "$SHELL_FILES" "$(bash -c 'echo $AGENTBOX_SHELL' 2>&1)"
same "interactive shells load them too"        "$SHELL_FILES" "$(bash -ic 'echo $AGENTBOX_SHELL' 2>/dev/null)"
same "Claude's Bash tool loads them (~/.bashrc)" "$SHELL_FILES" "$(env -i HOME="$HOME" PATH="$PATH" bash -c '. ~/.bashrc; echo $AGENTBOX_SHELL' 2>&1)"
same "the terminal settings load without errors" "" "$(bash -c true 2>&1)"

section "Home files"
for f in $HOME_FILES; do
    expect "home file in place: ~/$f"          test -e ~/"$f"
done
seed=$(mktemp -d) home=$(mktemp -d)
echo new >"$seed/a"; echo new >"$seed/b"; echo changed >"$home/a"
HOME=$home AGENTBOX_HOME_SEED=$seed AGENTBOX_NAME= agent-seed
same "home files: the agent's changes are kept" "changed new" "$(cat "$home/a" "$home/b" | xargs)"
rm -rf "$seed" "$home"

section Secrets
refuse "secrets are read-only"                 touch /run/secrets/agentbox-check
ask_github() { printf 'protocol=https\nhost=github.com\n\n' | GIT_TERMINAL_PROMPT=0 git credential fill 2>/dev/null | grep -q '^password=.'; }
if [ "$HAS_TOKEN" = yes ]; then
    expect "git push to GitHub uses the box's token" ask_github
else
    refuse "no GitHub credentials without a token" ask_github
fi

section Network
for host in $(cat /tmp/allowlist); do
    case $host in .*) continue ;; esac
    expect "allowed via proxy: $host"          via_proxy "$host"
done
refuse "refused via proxy: example.org"        via_proxy example.org
refuse "no direct route: https://1.1.1.1"      direct https://1.1.1.1
refuse "no direct route: https://github.com"   direct https://github.com

section "Isolation from other instances"
for other in $OTHER_PROXIES; do
    refuse "cannot reach instance ${other%%=*}" timeout 3 bash -c "exec 3<>/dev/tcp/${other#*=}/8888"
done

section "Privileges and limits"
refuse "no privilege escalation (mount)"       mount -t tmpfs none /mnt
same "memory limit is $MEMORY"                 "$MEMORY_BYTES" "$(cat /sys/fs/cgroup/memory.max 2>/dev/null)"
same "cpu limit is $CPUS"                      "$CPUS" "$(awk '{print $1 / $2}' /sys/fs/cgroup/cpu.max 2>/dev/null)"
same "process limit is 4096"                   4096 "$(cat /sys/fs/cgroup/pids.max 2>/dev/null)"

section GPU
if [ "$GPU" = yes ]; then
    expect "GPU render node opens"             sh -c 'exec 3<>/dev/dri/renderD128'
    expect "Vulkan sees the AMD GPU"           sh -c 'vulkaninfo --summary 2>/dev/null | grep -qi "radv\|amd"'
else
    refuse "no GPU devices (gpu=no)"           test -e /dev/dri/renderD128
fi

section Display
for _ in $(seq 20); do [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && break; sleep 0.5; done
expect "headless display takes screenshots"    grim /tmp/shot.png

# The supervisor (agent-start) against fake agents.
section Health
state() { cat /tmp/agent.state 2>/dev/null; }

AGENTBOX_SUPERVISE=1 AGENTBOX_READY_TIMEOUT=10 agent-start bash -c '
    echo "visit claude.ai/code in a browser"; sleep 3
    echo "Continue at https://claude.ai/code?environment=env_test"; sleep 60' </dev/null >/dev/null 2>&1 &
p=$!
sleep 1.5
refuse "health: intro text does not count as ready" agent-health
sleep 3
expect "health: ready once the session link appears" agent-health
kill -TERM "$p"; wait "$p"
same "health: stops cleanly" 0 "$?"

AGENTBOX_SUPERVISE=1 AGENTBOX_READY_TIMEOUT=2 agent-start sleep 60 </dev/null >/dev/null 2>&1
code=$?
if [ "$code" != 0 ] && [[ $(state) == stuck* ]]; then pass "health: a hung agent is stopped and restarted"; else fail "health: a hung agent is stopped and restarted (code $code, $(state))"; fi

AGENTBOX_SUPERVISE=1 AGENTBOX_AUTH_CHECK=false agent-start bash -c 'echo "Error: You must be logged in"; exit 1' </dev/null >/dev/null 2>&1 &
p=$!
sleep 3
if kill -0 "$p" 2>/dev/null && [[ $(state) == needs-login* ]] && ! agent-health >/dev/null; then
    pass "health: logged out waits for a login instead of looping"
else
    fail "health: logged out waits for a login instead of looping ($(state))"
fi
kill -TERM "$p"; wait "$p"

AGENTBOX_SUPERVISE=1 AGENTBOX_AUTH_CHECK=true agent-start bash -c 'exit 3' </dev/null >/dev/null 2>&1
code=$?
if [ "$code" = 3 ] && [[ $(state) == exited* ]]; then pass "health: a crash exits so Docker restarts it"; else fail "health: a crash exits so Docker restarts it (code $code, $(state))"; fi

section Tools
expect "claude runs"                           claude --version
