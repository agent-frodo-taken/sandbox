#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
SESSION="sbx-claude"

tmux new-session -d -s ${SESSION} -c "${SCRIPT_DIR}" "sbx env run"
