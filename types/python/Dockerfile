# python: Python 3 with venv and pip, plus uv.
FROM ghcr.io/astral-sh/uv:0.13.13 AS uv

FROM agentbox-base
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-pip python3-dev gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*
COPY --from=uv /uv /uvx /usr/local/bin/
ENV PATH=/root/.local/bin:$PATH
