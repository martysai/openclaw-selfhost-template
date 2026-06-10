#!/usr/bin/env bash
# Securely capture Discord + Gmail credentials for the digest workflow.
# Secrets are entered at hidden prompts and never echoed or placed in argv.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

DIR="$HOME/discord-digest"
mkdir -p "$DIR"
chmod 700 "$DIR"

echo "== Discord + Gmail credential setup for the digest workflow =="
echo

# --- Discord bot token ---
echo "[1/2] Discord bot token"
echo "      (from https://discord.com/developers/applications -> your app -> Bot -> Reset/Copy Token)"
DTOK=""
read -rsp "      Paste Discord bot token (Enter to skip): " DTOK; echo
if [ -n "$DTOK" ]; then
  if OCDTOK="$DTOK" python3 -c 'import json,os;print(json.dumps({"channels":{"discord":{"enabled":True,"token":os.environ["OCDTOK"]}}}))' \
      | openclaw config patch --stdin >/dev/null 2>&1; then
    echo "      stored channels.discord.token"
    openclaw plugins enable discord >/dev/null 2>&1 && echo "      discord plugin enabled" || true
  else
    echo "      ERROR storing Discord token (is the gateway running / config valid?)"
  fi
  DTOK=""; unset OCDTOK
else
  echo "      skipped."
fi
echo

# --- Gmail SMTP ---
echo "[2/2] Gmail app password (for sending the digest email)"
echo "      (from https://myaccount.google.com/apppasswords - needs 2-Step Verification on)"
GUSER=""
read -rp "      Gmail address [you@example.com]: " GUSER
GUSER="${GUSER:-you@example.com}"
GPASS=""
read -rsp "      Paste Gmail app password (Enter to skip): " GPASS; echo
if [ -n "$GPASS" ]; then
  GPASS_CLEAN="${GPASS// /}"   # Google shows the 16 chars with spaces; strip them
  umask 077
  cat > "$DIR/config.env" <<EOF
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_USER=$GUSER
SMTP_PASS=$GPASS_CLEAN
MAIL_FROM=$GUSER
MAIL_TO=you@example.com
EOF
  chmod 600 "$DIR/config.env"
  GPASS=""; GPASS_CLEAN=""
  echo "      wrote $DIR/config.env (chmod 600)"
  echo "      sending a test email to you@example.com ..."
  if printf 'OpenClaw VM email test: SMTP is working. You can ignore this message.\n' \
      | python3 "$DIR/send_email.py" --subject "OpenClaw test email"; then
    echo "      TEST EMAIL SENT - check your inbox."
  else
    echo "      TEST FAILED - re-run and re-check the app password."
  fi
else
  echo "      skipped."
fi

echo
echo "Done. Next: invite the bot to your servers and list the channel IDs you want digested in:"
echo "  $DIR/channels.txt   (one Discord channel ID per line)"
