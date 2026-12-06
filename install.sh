#!/usr/bin/env bash
# Install (or remove) the sbx-claude agent as a systemd user service.
#
#   ./install.sh              install, enable and start the service
#   ./install.sh --no-start   install and enable, but don't start it yet
#   ./install.sh --uninstall  stop, disable and remove the service
set -euo pipefail

SERVICE="sbx-claude"
REPO_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_FILE="${UNIT_DIR}/${SERVICE}.service"
ENV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/${SERVICE}"
ENV_FILE="${ENV_DIR}/env"

die() { echo "error: $*" >&2; exit 1; }

uninstall() {
  systemctl --user disable --now "${SERVICE}" 2>/dev/null || true
  rm -f "${UNIT_FILE}"
  systemctl --user daemon-reload
  echo "Removed ${SERVICE}. ${ENV_FILE} was left in place; delete it yourself if you no longer need it."
}

START=1
case "${1:-}" in
  "")          ;;
  --no-start)  START=0 ;;
  --uninstall) uninstall; exit 0 ;;
  *)           die "unknown option: $1 (use --no-start or --uninstall)" ;;
esac

command -v systemctl >/dev/null || die "systemctl not found; this needs a systemd-based Linux host"
systemctl --user show-environment >/dev/null 2>&1 \
  || die "no systemd user manager; log in normally (not via su/sudo) and retry"
SBX="$(command -v sbx)" || die "sbx not found in PATH"
command -v docker >/dev/null && ! docker info >/dev/null 2>&1 \
  && echo "warning: 'docker info' failed for $(id -un); the service may not be able to start sandboxes" >&2

# Optional environment file for the service (secrets go here, never in the repo).
mkdir -p "${ENV_DIR}"
if [[ ! -f "${ENV_FILE}" ]]; then
  ( umask 077; printf '# KEY=value lines, loaded by %s.service\n' "${SERVICE}" > "${ENV_FILE}" )
fi
chmod 600 "${ENV_FILE}"

mkdir -p "${UNIT_DIR}"
sed -e "/^#@/d" \
    -e "s|@REPO_DIR@|${REPO_DIR}|g" \
    -e "s|@SBX@|${SBX}|g" \
    -e "s|@ENV_FILE@|${ENV_FILE}|g" \
    -e "s|@PATH@|$(dirname "${SBX}"):/usr/local/bin:/usr/bin:/bin|g" \
    "${REPO_DIR}/systemd/${SERVICE}.service.in" > "${UNIT_FILE}"
echo "Wrote ${UNIT_FILE}"

systemctl --user daemon-reload
if (( START )); then
  systemctl --user enable --now "${SERVICE}"
else
  systemctl --user enable "${SERVICE}"
fi

# Keep user services running after logout and start them at boot.
if [[ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != "yes" ]]; then
  loginctl enable-linger "$(id -un)" \
    || echo "warning: could not enable lingering; run: sudo loginctl enable-linger $(id -un)" >&2
fi

echo
echo "Status: systemctl --user status ${SERVICE}"
echo "Logs:   journalctl --user -u ${SERVICE} -f"
