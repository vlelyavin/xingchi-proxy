#!/usr/bin/env bash
# xingchi-proxy installer: writes .env, installs a systemd user unit, starts and checks it.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$REPO_DIR/.env"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_NAME="xingchi-proxy.service"
UNIT_PATH="$UNIT_DIR/$UNIT_NAME"

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v python3 >/dev/null 2>&1 || die "python3 not found"
PY_OK=$(python3 - <<'PY'
import sys
print(1 if sys.version_info >= (3, 10) else 0)
PY
)
[ "$PY_OK" = "1" ] || die "Python 3.10+ required (found $(python3 -V 2>&1))"

say "xingchi-proxy installer"
say "repo: $REPO_DIR"
say ""

# --- API key ---------------------------------------------------------------
KEY="${XINGCHI_API_KEY:-}"
if [ -z "$KEY" ]; then
  printf 'xingchiapi.com API key (hidden input): '
  read -rs KEY
  printf '\n'
fi
[ -n "$KEY" ] || die "API key is required (or export XINGCHI_API_KEY before running)"

# --- listen address --------------------------------------------------------
HOST="${GATEWAY_HOST:-127.0.0.1}"
printf 'Listen host [%s]: ' "$HOST"
read -r input_host || true
HOST="${input_host:-$HOST}"

PORT="${GATEWAY_PORT:-8789}"
printf 'Listen port [%s]: ' "$PORT"
read -r input_port || true
PORT="${input_port:-$PORT}"

USER_AGENT="${XINGCHI_USER_AGENT:-codex_cli_rs/0.150.0}"
say ""
say "Upstream client User-Agent [${USER_AGENT}]"
say "  upstream rejects versions older than 0.150.0; leave as is unless it moved."
printf 'User-Agent [%s]: ' "$USER_AGENT"
read -r input_ua || true
USER_AGENT="${input_ua:-$USER_AGENT}"

# --- optional egress proxy -------------------------------------------------
PROXY="${EGRESS_PROXY:-}"
printf 'Optional egress proxy URL (http://user:pass@host:port), empty for direct: '
read -r input_proxy || true
PROXY="${input_proxy:-$PROXY}"

# --- write .env ------------------------------------------------------------
umask 077
{
  printf 'XINGCHI_API_KEY=%s\n' "$KEY"
  printf 'XINGCHI_BASE_URL=https://api.xingchiapi.com\n'
  printf 'XINGCHI_USER_AGENT=%s\n' "$USER_AGENT"
  printf 'GATEWAY_HOST=%s\n' "$HOST"
  printf 'GATEWAY_PORT=%s\n' "$PORT"
  printf 'GATEWAY_UPSTREAM_TIMEOUT=300\n'
  if [ -n "$PROXY" ]; then
    printf 'http_proxy=%s\n' "$PROXY"
    printf 'https_proxy=%s\n' "$PROXY"
  fi
} > "$ENV_FILE"
chmod 600 "$ENV_FILE"
say ""
say "wrote $ENV_FILE (0600)"

# --- systemd user unit -----------------------------------------------------
mkdir -p "$UNIT_DIR"
sed "s|@REPO@|$REPO_DIR|g" "$REPO_DIR/systemd/xingchi-proxy.service.in" > "$UNIT_PATH"
say "installed $UNIT_PATH"

if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
  systemctl --user daemon-reload
  systemctl --user enable --now "$UNIT_NAME"
  say "started $UNIT_NAME"

  ok=0
  for _ in $(seq 1 20); do
    if curl -fsS -m 2 "http://$HOST:$PORT/healthz" >/dev/null 2>&1; then ok=1; break; fi
    sleep 0.5
  done
  if [ "$ok" = "1" ]; then
    say "health check: OK (http://$HOST:$PORT/healthz)"
  else
    say "health check: FAILED — see: journalctl --user -u $UNIT_NAME -n 50 --no-pager"
    exit 1
  fi
  say ""
  say "done. Point your client at http://$HOST:$PORT/v1"
  say "logs: journalctl --user -u $UNIT_NAME -f"
else
  say ""
  say "systemd --user not available in this session."
  say "Run manually:  set -a; . $ENV_FILE; set +a; python3 $REPO_DIR/gateway.py"
fi
