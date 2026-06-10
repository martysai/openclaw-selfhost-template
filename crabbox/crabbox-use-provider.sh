#!/usr/bin/env bash
# Switch the active Crabbox provider between the Daytona primary and the Modal
# backup. Rewrites ~/.config/crabbox/config.yaml (0600) and restarts the gateway
# so OpenClaw's crabbox runs pick up the change. Keys are stored separately by
# crabbox-set-key.sh; this only flips which provider is active.
#
#   ./crabbox-use-provider.sh daytona   # primary (free $200 credit, native sync)
#   ./crabbox-use-provider.sh modal     # backup  ($30/mo recurring, venv client)
set -euo pipefail

P="${1:-}"
CFG="$HOME/.config/crabbox/config.yaml"
mkdir -p "$(dirname "$CFG")"

case "$P" in
  daytona)
    printf 'provider: daytona\ntarget: linux\narch: amd64\ndaytona:\n  snapshot: daytona-small\n' > "$CFG" ;;
  modal)
    printf 'provider: modal\ntarget: linux\narch: amd64\nmodal:\n  python: %s/venvs/modal/bin/python\n' "$HOME" > "$CFG" ;;
  *)
    echo "usage: $0 daytona|modal" >&2; exit 1 ;;
esac
chmod 600 "$CFG"

systemctl --user restart openclaw-gateway 2>/dev/null || true
sleep 2

echo "Active Crabbox provider: $P"
# Surface remaining setup (e.g. missing key) without leaking secrets.
set -a; [ -f "$HOME/.config/crabbox/provider.env" ] && . "$HOME/.config/crabbox/provider.env"; set +a
crabbox doctor 2>&1 | grep -iE 'provider|failed|ok .*ssh-key' | head
