# Base of every agent's world: Claude Code, the supervisor, a headless display
# and common tools. Each server type in types/ builds on top of this. The root
# filesystem is read-only at runtime.
FROM debian:trixie-slim

ARG CLAUDE_VERSION=stable

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        bash ca-certificates curl git jq less make procps ripgrep unzip xz-utils \
        sway grim xwayland fonts-dejavu-core \
        mesa-vulkan-drivers libgl1-mesa-dri vulkan-tools \
    && rm -rf /var/lib/apt/lists/*

# Claude Code, installed system-wide so the home volume can't shadow it.
# Updates come from rebuilding (./box build), not from the agent.
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- "${CLAUDE_VERSION}" \
    && install -m 0755 "$(readlink -f /root/.local/bin/claude)" /usr/local/bin/claude \
    && rm -rf /root/.local /root/.claude /root/.claude.json \
    && claude --version

# The Docker CLI with compose and buildx. It talks to a daemon only in boxes
# with the docker profile (profiles/docker), each with a private daemon.
COPY --from=docker:29-cli /usr/local/bin/docker /usr/local/bin/
COPY --from=docker:29-cli /usr/local/libexec/docker/cli-plugins/ /usr/local/libexec/docker/cli-plugins/

COPY agent-start agent-health agent-seed git-credential-agentbox /usr/local/bin/
COPY gitconfig /etc/gitconfig
COPY sway.conf bashenv /etc/agentbox/
ENV BASH_ENV=/etc/agentbox/bashenv

ENTRYPOINT ["/usr/local/bin/agent-start"]
