#!/usr/bin/env bash
# Smoke-test the crabbox run pipeline with ZERO cloud credentials by using this
# VM as its own static SSH target. Proves sync -> remote exec -> stream -> release.
# Reversible: only adds a localhost-authorized key + a throwaway git repo.
set -uo pipefail

KEY="$HOME/.ssh/id_ed25519"
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
if [ ! -f "$KEY" ]; then
  ssh-keygen -t ed25519 -f "$KEY" -N "" -C crabbox-localhost -q
fi
touch "$HOME/.ssh/authorized_keys"; chmod 600 "$HOME/.ssh/authorized_keys"
PUB="$(cat "$KEY.pub")"
grep -qF "$PUB" "$HOME/.ssh/authorized_keys" || echo "$PUB" >> "$HOME/.ssh/authorized_keys"
ssh-keyscan -p 22 127.0.0.1 2>/dev/null >> "$HOME/.ssh/known_hosts" || true

echo "=== self-ssh check ==="
ssh -i "$KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -p 22 ${USER}@127.0.0.1 'echo SELF_SSH_OK' || {
  echo "self-ssh failed"; exit 1; }

echo "=== prepare throwaway checkout ==="
mkdir -p "$HOME/crabbox-smoketest"
cd "$HOME/crabbox-smoketest" || exit 1
git init -q 2>/dev/null || true
echo "crabbox smoke $(date -u +%FT%TZ)" > hello.txt
git add -A
git -c user.email=you@example.com -c user.name="Your Name" commit -qm "smoke" 2>/dev/null || true

echo "=== crabbox run (static ssh -> localhost) ==="
timeout 150 crabbox run -provider ssh \
  -static-host 127.0.0.1 -static-user "${USER}" -static-port 22 \
  -static-work-root /tmp/crabbox-work \
  -- echo crabbox-ok
RC=$?
echo "=== crabbox run exit code: $RC ==="
exit $RC
