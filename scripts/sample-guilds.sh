#!/usr/bin/env bash
# Sample text-channel names for each guild the bot can see.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

for g in "$@"; do
  echo "=== guild $g ==="
  openclaw message channel list --channel discord --guild-id "$g" --json 2>/dev/null > /tmp/g.json
  python3 - "$g" <<'PY'
import json, sys
try:
    d = json.load(open("/tmp/g.json"))
except Exception as e:
    print("parse-error", e); sys.exit(0)
chans = d.get("payload", {}).get("channels", [])
text = [c.get("name") for c in chans if c.get("type") in (0, 5)]
print("total_channels=%d text_channels=%d" % (len(chans), len(text)))
print("sample:", text[:8])
PY
done
