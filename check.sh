#!/bin/bash
# Checks that one instance's box holds, from inside a fresh agent container
# with the same mounts, network, limits and devices as the running agent.
# Run it through `./box check <name>`, which sets NAME, TYPE, CPUS, MEMORY, GPU,
# SECRETS_DIR, COMPOSE_FILE and OTHER_PROXIES.
set -uo pipefail
cd "$(dirname "$0")"
: "${NAME:?run this through ./box check}"

workspace=workspaces/$NAME
marker=".agentbox-check-$$"
rm -f "$workspace/$marker"

docker compose up -d proxy >/dev/null 2>&1 || { echo "FAIL could not start the proxy"; exit 1; }
for _ in $(seq 20); do
    docker compose exec -T proxy sh -c 'nc -z 127.0.0.1 8888' >/dev/null 2>&1 && break
    sleep 0.5
done

memory_bytes=$(numfmt --from=iec "${MEMORY^^}")
allow_rules=$(jq '.permissions.allow | length' ".state/$NAME/claude/managed-settings.json")
skills=$(sed -n 's|^.claude/skills/\([^	]*\).*|\1|p' ".state/$NAME/managed.txt" | tr '\n' ' ')
rules=$(sed -n 's|^.claude/rules/\([^	]*\).*|\1|p' ".state/$NAME/managed.txt" | tr '\n' ' ')
[ -s "$SECRETS_DIR/github-token" ] && has_token=yes || has_token=no

inside=$(
    cat <<'EOF'
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; }
expect() { local name=$1; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
refuse() { local name=$1; shift; if "$@" >/dev/null 2>&1; then fail "$name"; else pass "$name"; fi; }
via_proxy() { curl -sS -o /dev/null -m 15 "https://$1"; }
direct() { curl -sS -o /dev/null -m 8 --noproxy '*' "$1"; }
work=/work/$NAME

# Files
refuse "host home folders are not visible"    test -e /home/frodo
refuse "other workspaces are not visible"     sh -c 'ls /work | grep -vx "$NAME" | grep -q .'
expect "workspace is writable"                 touch "$work/$MARKER"
refuse "system files are read-only"            touch /usr/agentbox-check
refuse "managed settings are read-only"        sh -c 'echo {} > /etc/claude-code/managed-settings.json'
expect "managed settings: only their rules apply" jq -e '.allowManagedPermissionRulesOnly == true' /etc/claude-code/managed-settings.json
n=$(jq '.permissions.allow | length' /etc/claude-code/managed-settings.json)
if [ "$n" = "$ALLOW_RULES" ]; then pass "managed settings: base + $TYPE rules ($n)"; else fail "managed settings: base + $TYPE rules (want $ALLOW_RULES, got $n)"; fi
mounts=$(awk '$2 ~ /^\/(work|root|etc\/claude-code|run\/secrets)/ {print $2}' /proc/self/mounts | sort | tr '\n' ' ')
want="/etc/claude-code /root /run/secrets $work "
if [ "$mounts" = "$want" ]; then pass "only the expected host mounts"; else fail "only the expected host mounts (got: $mounts)"; fi

# Managed skills, rules and instructions
m=/etc/claude-code
for s in $SKILLS; do
    expect "skill installed: $s"               test -s "$m/.claude/skills/$s/SKILL.md"
done
for r in $RULES; do
    expect "rule installed: $r"                test -s "$m/.claude/rules/$r"
done
expect "box instructions installed (CLAUDE.md)" test -s "$m/CLAUDE.md"
refuse "managed skills are read-only"          mkdir "$m/.claude/skills/agentbox-check"
expect "the agent can write its own skills"    sh -c 'mkdir -p ~/.claude/skills && touch ~/.claude/skills/.agentbox-check && rm ~/.claude/skills/.agentbox-check'

# Secrets
refuse "secrets are read-only"                 touch /run/secrets/agentbox-check
ask_github() { printf 'protocol=https\nhost=github.com\n\n' | GIT_TERMINAL_PROMPT=0 git credential fill 2>/dev/null | grep -q '^password=.'; }
if [ "$HAS_TOKEN" = yes ]; then
    expect "git push to GitHub uses the box's token" ask_github
else
    refuse "no GitHub credentials without a token" ask_github
fi

# Network
for host in $(cat /tmp/allowlist); do
    case $host in .*) continue ;; esac
    expect "allowed via proxy: $host" via_proxy "$host"
done
refuse "refused via proxy: example.org"        via_proxy example.org
refuse "no direct route: https://1.1.1.1"      direct https://1.1.1.1
refuse "no direct route: https://github.com"   direct https://github.com

# Isolation from the other instances
for other in $OTHER_PROXIES; do
    refuse "cannot reach instance ${other%%=*}" timeout 3 bash -c "exec 3<>/dev/tcp/${other#*=}/8888"
done

# Privileges and resources
refuse "no privilege escalation (mount)"       mount -t tmpfs none /mnt
mem=$(cat /sys/fs/cgroup/memory.max 2>/dev/null)
if [ "$mem" = "$MEMORY_BYTES" ]; then pass "memory limit is $MEMORY"; else fail "memory limit is $MEMORY (got: ${mem:-none})"; fi
cpu=$(awk '{print $1 / $2}' /sys/fs/cgroup/cpu.max 2>/dev/null)
if [ "$cpu" = "$CPUS" ]; then pass "cpu limit is $CPUS"; else fail "cpu limit is $CPUS (got: ${cpu:-none})"; fi
pids=$(cat /sys/fs/cgroup/pids.max 2>/dev/null)
if [ "$pids" = "4096" ]; then pass "process limit is 4096"; else fail "process limit is 4096 (got: ${pids:-none})"; fi

# GPU
if [ "$GPU" = yes ]; then
    expect "GPU render node opens"             sh -c 'exec 3<>/dev/dri/renderD128'
    expect "Vulkan sees the AMD GPU"           sh -c 'vulkaninfo --summary 2>/dev/null | grep -qi "radv\|amd"'
else
    refuse "no GPU devices (gpu=no)"           test -e /dev/dri/renderD128
fi

# Display
for _ in $(seq 20); do [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && break; sleep 0.5; done
expect "headless display takes screenshots"    grim /tmp/shot.png

# Tools
expect "claude runs"                           claude --version
EOF
    echo "# Tools for type $TYPE"
    cat "types/$TYPE/check.sh"
    cat <<'EOF'

# Health: the supervisor (agent-start) against fake agents.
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
if [ $? = 0 ]; then pass "health: stops cleanly"; else fail "health: stops cleanly"; fi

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
EOF
)

out=$(docker compose run --rm -T --no-deps \
    -e AGENTBOX_SUPERVISE=0 -e NAME -e TYPE -e CPUS -e MEMORY -e GPU -e OTHER_PROXIES="${OTHER_PROXIES:-}" \
    -e MARKER="$marker" -e MEMORY_BYTES="$memory_bytes" -e ALLOW_RULES="$allow_rules" \
    -e SKILLS="$skills" -e RULES="$rules" -e HAS_TOKEN="$has_token" \
    -v "$PWD/.state/$NAME/allowlist.txt:/tmp/allowlist:ro" \
    agent bash -c "$inside" 2>&1)
echo "$out" | grep -E '^(PASS|FAIL) ' | sed 's/^/    /'

# The host side of the shared folder.
if [ -e "$workspace/$marker" ] && [ "$(stat -c %u "$workspace/$marker")" = "$(id -u)" ]; then
    echo "    PASS files the agent writes are yours on the host"
else
    echo "    FAIL files the agent writes are yours on the host"
    out+=$'\nFAIL'
fi
rm -f "$workspace/$marker"

if echo "$out" | grep -q '^FAIL'; then
    echo "$out" | grep -vE '^(PASS|FAIL)' | tail -20 | sed 's/^/    | /'
    echo "    $NAME: some checks failed"
    exit 1
fi
echo "    $NAME: all $(echo "$out" | grep -c '^PASS') checks passed, plus the host side"
