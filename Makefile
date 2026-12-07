.PHONY: up down restart login setup status logs shell check denied allow

COMPOSE := docker compose
RC := claude remote-control --name agentbox --permission-mode dontAsk

# Build (if needed), start everything, and wait until the agent is up.
up:
	mkdir -p workspace
	$(COMPOSE) up -d --build --wait --wait-timeout 180 || { $(MAKE) -s status; exit 1; }

down:
	$(COMPOSE) down

restart:
	$(COMPOSE) restart agent

# Sign in with your claude.ai account (once, and again when the login expires).
login:
	$(COMPOSE) stop agent
	$(COMPOSE) run --rm agent claude auth login
	$(COMPOSE) run --rm agent claude auth status --text
	$(MAKE) -s up

# Run the agent in this terminal to answer first-run prompts; Ctrl-C when done.
setup:
	$(COMPOSE) stop agent
	-$(COMPOSE) run --rm agent $(RC)
	$(MAKE) -s up

# Containers, and what the agent is doing (ready, starting, needs-login, ...).
status:
	@$(COMPOSE) ps
	@printf 'agent: '; $(COMPOSE) exec -T agent cat /tmp/agent.state 2>/dev/null || echo 'not running'

logs:
	$(COMPOSE) logs -f agent

shell:
	$(COMPOSE) exec agent bash

# Prove the box holds: files, network, settings, resources, GPU, display.
check:
	./check.sh

# Hosts the proxy refused, for deciding what to add to policy/allowlist.txt.
denied:
	$(COMPOSE) exec -T -u squid proxy cat /var/log/squid/access.log | awk '$$4 ~ /DENIED/ {print $$6}' | sort | uniq -c | sort -rn

# Apply policy/allowlist.txt. Only the proxy restarts; sessions stay up.
allow:
	$(COMPOSE) restart proxy
