#!/usr/bin/env bash
# List the guilds the configured Discord bot belongs to, with names.
# Reads the bot token from OpenClaw config; never prints the token.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

TOKEN="$(openclaw config get channels.discord.token 2>/dev/null | tr -d '\r\n' | sed 's/^"//; s/"$//')"
if [ -z "$TOKEN" ]; then
  echo "NO_TOKEN_IN_CONFIG"
  exit 1
fi

curl -fsS -H "Authorization: Bot $TOKEN" \
  "https://discord.com/api/v10/users/@me/guilds" 2>/dev/null \
  | python3 -c 'import sys,json
data=json.load(sys.stdin)
for g in data:
    print(g["id"], "::", g.get("name"), "owner=" + str(g.get("owner")))'
