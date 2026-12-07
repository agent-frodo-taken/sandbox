# godot: Godot editor. Renders on the GPU (Vulkan) to the agent's headless
# display; give the instance gpu=yes in instances.conf.
FROM agentbox-base

ARG GODOT_VERSION=4.7.2
RUN apt-get update && apt-get install -y --no-install-recommends \
        libfontconfig1 libxkbcommon0 libwayland-client0 libwayland-cursor0 libwayland-egl1 \
        libdecor-0-0 libx11-6 libxcursor1 libxinerama1 libxrandr2 libxi6 libxext6 \
        libasound2 libpulse0 libgl1 libegl1 libdbus-1-3 \
    && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/godot.zip \
        "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" \
    && unzip -q /tmp/godot.zip -d /tmp/godot \
    && install -m 0755 /tmp/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /usr/local/bin/godot \
    && rm -rf /tmp/godot /tmp/godot.zip \
    && godot --headless --version
