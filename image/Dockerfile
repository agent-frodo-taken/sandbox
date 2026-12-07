# The agent's world: its OS, tools and binaries. The root filesystem is
# read-only at runtime, so changing what the agent has means changing this file
# and running `make up` (which rebuilds).
FROM debian:trixie-slim

ARG GO_VERSION=1.27.4
ARG CLAUDE_VERSION=stable

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        bash ca-certificates curl git jq less make procps ripgrep unzip xz-utils \
        gcc libc6-dev \
        sway grim xwayland fonts-dejavu-core \
        mesa-vulkan-drivers libgl1-mesa-dri vulkan-tools \
    && rm -rf /var/lib/apt/lists/*

# Go toolchain.
RUN curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" | tar -C /usr/local -xz
ENV PATH=/usr/local/go/bin:/root/go/bin:$PATH

# Claude Code, installed system-wide so the home volume can't shadow it.
# Updates come from rebuilding the image, not from the agent.
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- "${CLAUDE_VERSION}" \
    && install -m 0755 "$(readlink -f /root/.local/bin/claude)" /usr/local/bin/claude \
    && rm -rf /root/.local /root/.claude /root/.claude.json \
    && claude --version

COPY agent-start agent-health /usr/local/bin/
COPY sway.conf /etc/agentbox/sway.conf

WORKDIR /workspace
ENTRYPOINT ["/usr/local/bin/agent-start"]
