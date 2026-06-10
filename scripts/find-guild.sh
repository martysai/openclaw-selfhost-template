#!/usr/bin/env bash
set +e
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

GUILDS="1472084066915586118 1463221958777901349 1456806362351669492 720306836787429448 1456350064065904867 1431911493884051468 1358869848138059966 1072196207201501266 1037326658807533628 935519150305050644 879548962464493619 1341850310959828993 1341148889390252092 1179035537009545276"

for g in $GUILDS; do
  out=$(openclaw message channel list --channel discord --guild-id "$g" --json 2>/dev/null)
  if echo "$out" | grep -q '"id"'; then
    cnt=$(echo "$out" | grep -c '"id"')
    echo "GUILD_FOUND=$g channels~=$cnt"
  fi
done
echo "SCAN_DONE"
