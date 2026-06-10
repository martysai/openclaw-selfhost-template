#!/usr/bin/env bash
# Store a Crabbox provider's API credential(s) securely and wire them into both
# the OpenClaw gateway and interactive shells. Credentials are read at HIDDEN
# prompts and stored only in a 0600 env file; never printed or in a cmdline.
#
#   ./crabbox-set-key.sh            # daytona (default): DAYTONA_API_KEY
#   ./crabbox-set-key.sh modal      # modal backup: MODAL_TOKEN_ID + MODAL_TOKEN_SECRET
#
# Keys for both providers can coexist in the env file; crabbox reads whichever
# the active provider (see crabbox-use-provider.sh) needs.
set -euo pipefail

PROVIDER="${1:-daytona}"
ENVFILE="$HOME/.config/crabbox/provider.env"
DROPIN_DIR="$HOME/.config/systemd/user/openclaw-gateway.service.d"

command -v crabbox >/dev/null 2>&1 || { echo "crabbox not installed" >&2; exit 1; }
mkdir -p "$(dirname "$ENVFILE")" "$DROPIN_DIR"
chmod 700 "$(dirname "$ENVFILE")"
umask 077
touch "$ENVFILE"; chmod 600 "$ENVFILE"

upsert() { # upsert VAR=VALUE into ENVFILE, replacing any prior line for VAR
  local var="$1" val="$2"
  grep -vE "^${var}=" "$ENVFILE" > "$ENVFILE.tmp" 2>/dev/null || true
  printf '%s=%s\n' "$var" "$val" >> "$ENVFILE.tmp"
  mv "$ENVFILE.tmp" "$ENVFILE"; chmod 600 "$ENVFILE"
}

case "$PROVIDER" in
  daytona)
    read -rsp "Paste DAYTONA_API_KEY (hidden): " K; echo
    [ -z "${K:-}" ] && { echo "No key entered, aborting." >&2; exit 1; }
    upsert DAYTONA_API_KEY "$K"; unset K ;;
  modal)
    read -rsp "Paste MODAL_TOKEN_ID (hidden): " I; echo
    read -rsp "Paste MODAL_TOKEN_SECRET (hidden): " S; echo
    { [ -z "${I:-}" ] || [ -z "${S:-}" ]; } && { echo "Missing token, aborting." >&2; exit 1; }
    upsert MODAL_TOKEN_ID "$I"; upsert MODAL_TOKEN_SECRET "$S"; unset I S ;;
  *)
    echo "unknown provider: $PROVIDER (use: daytona | modal)" >&2; exit 1 ;;
esac

# Gateway sees the keys via a systemd drop-in EnvironmentFile.
cat > "$DROPIN_DIR/crabbox-provider.conf" <<EOF
[Service]
EnvironmentFile=$ENVFILE
EOF
systemctl --user daemon-reload
systemctl --user restart openclaw-gateway
sleep 3

# Interactive SSH shells source it too (idempotent).
LINE="[ -f \"$ENVFILE\" ] && set -a && . \"$ENVFILE\" && set +a"
grep -qF "$ENVFILE" "$HOME/.bashrc" 2>/dev/null || printf '\n# Crabbox provider keys\n%s\n' "$LINE" >> "$HOME/.bashrc"

echo "---- stored ----"
echo "keys present: $(awk -F= '{printf "%s ", $1}' "$ENVFILE")"
echo "gateway: $(systemctl --user is-active openclaw-gateway)"
echo "active provider: $(grep -E '^provider:' "$HOME/.config/crabbox/config.yaml" 2>/dev/null | awk '{print $2}')"
echo "Tip: switch primary/backup with ./crabbox-use-provider.sh daytona|modal"
