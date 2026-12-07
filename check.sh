#!/bin/bash
# Checks that the box holds, from inside a fresh agent container that has the
# same mounts, network, limits and devices as the running agent.
set -uo pipefail
cd "$(dirname "$0")"

workspace=${AGENTBOX_WORKSPACE:-./workspace}
mkdir -p "$workspace"
marker=".agentbox-check-$$"
rm -f "$workspace/$marker"

docker compose up -d proxy >/dev/null 2>&1 || { echo "FAIL could not start the proxy"; exit 1; }
for _ in $(seq 20); do
    docker compose exec -T proxy sh -c 'nc -z 127.0.0.1 8888' >/dev/null 2>&1 && break
    sleep 0.5
done

inside=$(cat <<'EOF'
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; }
expect() { local name=$1; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
refuse() { local name=$1; shift; if "$@" >/dev/null 2>&1; then fail "$name"; else pass "$name"; fi; }
via_proxy() { curl -sS -o /dev/null -m 15 "https://$1"; }
direct() { curl -sS -o /dev/null -m 8 --noproxy '*' "$1"; }

# Files
refuse "host home folders are not visible"    test -e /home/frodo
expect "workspace is writable"                 touch "/workspace/$MARKER"
refuse "system files are read-only"            touch /usr/agentbox-check
refuse "managed settings are read-only"        sh -c 'echo {} > /etc/claude-code/managed-settings.json'
expect "managed settings are in place"         jq -e '.allowManagedPermissionRulesOnly == true' /etc/claude-code/managed-settings.json
mounts=$(awk '$2 ~ /^\/(workspace|root|etc\/claude-code)/ {print $2}' /proc/self/mounts | sort | tr '\n' ' ')
if [ "$mounts" = "/etc/claude-code/managed-settings.json /root /workspace " ]; then pass "only the expected host mounts"; else fail "only the expected host mounts (got: $mounts)"; fi

# Network
for host in $(cat /tmp/allowlist); do
    case $host in \*.*) continue ;; esac
    expect "allowed via proxy: $host" via_proxy "$host"
done
refuse "refused via proxy: example.org"        via_proxy example.org
refuse "no direct route: https://1.1.1.1"      direct https://1.1.1.1
refuse "no direct route: https://github.com"   direct https://github.com

# Privileges and resources
refuse "no privilege escalation (mount)"       mount -t tmpfs none /mnt
mem=$(cat /sys/fs/cgroup/memory.max 2>/dev/null)
if [ "$mem" = "4294967296" ]; then pass "memory limit is 4g"; else fail "memory limit is 4g (got: ${mem:-none})"; fi
pids=$(cat /sys/fs/cgroup/pids.max 2>/dev/null)
if [ "$pids" = "2048" ]; then pass "process limit is 2048"; else fail "process limit is 2048 (got: ${pids:-none})"; fi

# GPU
expect "GPU render node opens"                 sh -c 'exec 3<>/dev/dri/renderD128'
expect "Vulkan sees the AMD GPU"               sh -c 'vulkaninfo --summary 2>/dev/null | grep -qi "radv\|amd"'

# Display
for _ in $(seq 20); do [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && break; sleep 0.5; done
expect "headless display takes screenshots"    grim /tmp/shot.png

# Tools
expect "claude runs"                           claude --version
expect "go runs"                               go version

# Health: the supervisor (agent-start) against fake agents.
state() { cat /tmp/agent.state 2>/dev/null; }

AGENTBOX_READY_TIMEOUT=10 agent-start bash -c '
    echo "visit claude.ai/code in a browser"; sleep 3
    echo "Continue at https://claude.ai/code?environment=env_test"; sleep 60' </dev/null >/dev/null 2>&1 &
p=$!
sleep 1.5
refuse "health: intro text does not count as ready" agent-health
sleep 3
expect "health: ready once the session link appears" agent-health
kill -TERM "$p"; wait "$p"
if [ $? = 0 ]; then pass "health: stops cleanly"; else fail "health: stops cleanly"; fi

AGENTBOX_READY_TIMEOUT=2 agent-start sleep 60 </dev/null >/dev/null 2>&1
code=$?
if [ "$code" != 0 ] && [[ $(state) == stuck* ]]; then pass "health: a hung agent is stopped and restarted"; else fail "health: a hung agent is stopped and restarted (code $code, $(state))"; fi

AGENTBOX_AUTH_CHECK=false agent-start bash -c 'echo "Error: You must be logged in"; exit 1' </dev/null >/dev/null 2>&1 &
p=$!
sleep 3
if kill -0 "$p" 2>/dev/null && [[ $(state) == needs-login* ]] && ! agent-health >/dev/null; then
    pass "health: logged out waits for make login instead of looping"
else
    fail "health: logged out waits for make login instead of looping ($(state))"
fi
kill -TERM "$p"; wait "$p"

AGENTBOX_AUTH_CHECK=true agent-start bash -c 'exit 3' </dev/null >/dev/null 2>&1
code=$?
if [ "$code" = 3 ] && [[ $(state) == exited* ]]; then pass "health: a crash exits so Docker restarts it"; else fail "health: a crash exits so Docker restarts it (code $code, $(state))"; fi
EOF
)

out=$(docker compose run --rm -T --no-deps \
    -e MARKER="$marker" \
    -v "$PWD/policy/allowlist.txt:/tmp/allowlist:ro" \
    --entrypoint /usr/local/bin/agent-start agent bash -c "$inside" 2>&1)
echo "$out" | grep -E '^(PASS|FAIL) '

# The host side of the shared folder.
if [ -e "$workspace/$marker" ] && [ "$(stat -c %u "$workspace/$marker")" = "$(id -u)" ]; then
    echo "PASS files the agent writes are yours on the host"
else
    echo "FAIL files the agent writes are yours on the host"
    echo "$out" | grep -vE '^(PASS|FAIL) ' | tail -20
fi
rm -f "$workspace/$marker"

if echo "$out" | grep -q '^FAIL '; then
    echo "$out" | grep -vE '^(PASS|FAIL) ' | tail -20
    exit 1
fi
echo "All checks passed."
