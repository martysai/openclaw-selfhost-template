#!/usr/bin/env bash
# GitOps deploy agent for the OpenClaw VM.
#
# Pull-based CD: the VM pulls OWNER/openclaw-selfhost-template (read-only deploy key) and
# reconciles its own runtime to the repo. No inbound access, no CI->VM push, so
# it respects the Tailscale/NSG lockdown. Idempotent and safe to run on a timer.
#
# Steps:
#   1. git fetch origin main, then hard-reset the local mirror to it
#      (any local divergence is preserved on a backup/ branch first)
#   2. if nothing changed, exit quietly
#   3. sync repo script dirs -> their runtime locations (rsync, no deletes)
#   4. apply the declarative plugin/skill desired-state (additive config patch)
#   5. restart only the affected systemd user units
#
# Logs to ~/gitops/deploy.log. Never deletes user data or secrets.
set -uo pipefail
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1

REPO="$HOME/gitops/openclaw"
LOG="$HOME/gitops/deploy.log"
export GIT_SSH_COMMAND="ssh -i $HOME/.ssh/openclaw_deploy -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "[$(ts)] $*" >> "$LOG"; }

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1
REEXEC="${OPENCLAW_GITOPS_REEXEC:-0}"

cd "$REPO" || { log "repo missing at $REPO"; exit 1; }

before="$(git rev-parse HEAD 2>/dev/null)"
# On a self-update re-exec the mirror is already at origin, so carry the real
# pre-deploy SHA forward to keep the change/diff logic correct.
[ "$REEXEC" = "1" ] && before="${OPENCLAW_GITOPS_BEFORE:-$before}"
git fetch --quiet origin main 2>>"$LOG" || { log "fetch failed"; exit 1; }
git -c advice.detachedHead=false checkout --quiet main 2>>"$LOG" || true
# The mirror is a disposable reflection of origin/main, not a place to author
# work. If something committed locally here (e.g. another session sharing this
# clone), preserve it on a timestamped backup branch before hard-resetting so no
# work is ever lost, then reconcile cleanly. This keeps GitOps unblocked even
# when the working tree or history has diverged.
if ! git merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
  backup="backup/local-$(date -u +%Y%m%d-%H%M%S)"
  git branch -f "$backup" HEAD 2>>"$LOG" || true
  log "local divergence preserved on $backup before reset"
fi
git reset --hard --quiet origin/main 2>>"$LOG" || { log "reset to origin/main failed"; exit 1; }
after="$(git rev-parse HEAD 2>/dev/null)"

if [ "$FORCE" -eq 0 ] && [ "$REEXEC" != "1" ] && [ "$before" = "$after" ]; then
  log "no change ($after); nothing to deploy"
  exit 0
fi
log "deploying $before -> $after"

# Self-update safety: if this deploy changed the agent script itself, re-exec the
# new version. Bash reads scripts incrementally, so continuing would risk running
# a half-old/half-new script after the reset above. The env guard prevents loops;
# OPENCLAW_GITOPS_BEFORE preserves the real pre-deploy SHA across the re-exec.
SELF="$REPO/automation/gitops-deploy.sh"
if [ "$REEXEC" != "1" ] && [ "$before" != "$after" ] &&
   ! git diff --quiet "$before" "$after" -- automation/gitops-deploy.sh 2>/dev/null; then
  log "agent script changed; re-exec new version"
  chmod +x "$SELF" 2>/dev/null || true
  OPENCLAW_GITOPS_REEXEC=1 OPENCLAW_GITOPS_BEFORE="$before" exec "$SELF" "$@"
fi

changed_units=()

sync_dir() {
  local src="$1" dst="$2" unit="${3:-}"
  [ -d "$REPO/$src" ] || return 0
  mkdir -p "$dst"
  # --no-perms keeps existing modes; we never delete (no --delete) to protect
  # runtime files like config.env, target.env, *.sqlite.
  if rsync -rtu --exclude '.gitignore' "$REPO/$src/" "$dst/" >>"$LOG" 2>&1; then
    chmod +x "$dst"/*.sh "$dst"/*.py 2>/dev/null || true
    log "synced $src -> $dst"
    [ -n "$unit" ] && changed_units+=("$unit")
  else
    log "rsync failed for $src"
  fi
}

# Script dirs -> runtime homes (only files; secrets/state are never overwritten
# because they are not tracked in the repo and rsync has no --delete).
sync_dir "scripts" "$HOME/discord-digest" "discord-digest.timer"
sync_dir "azure-budget" "$HOME/azure-budget" "azure-budget.timer"
sync_dir "browser-automation" "$HOME/browser-use" ""
sync_dir "health-check" "$HOME/health-check" "openclaw-health.timer"

# Re-apply the OpenClaw encrypted-content matcher patch (idempotent). OpenClaw's
# inline strip+retry only matches the OpenAI literal, not GitHub Copilot's error
# phrasing, so without this a Copilot token re-warm makes sessions 400 terminally.
# An `openclaw` update replaces dist and reverts the patch; this restores it and
# restarts the gateway only when it actually re-applied.
if [ -f "$REPO/automation/patch-openclaw.sh" ]; then
  if bash "$REPO/automation/patch-openclaw.sh" 2>>"$LOG" | grep -q PATCH_APPLIED; then
    log "re-applied openclaw encrypted-content matcher patch"
    changed_units+=("openclaw-gateway.service")
  fi
fi

# Apply the declarative plugin/skill desired state (additive merge). Plugin and
# skill toggles only take effect after a gateway restart, but `config patch`
# rewrites the file on every run, so the file hash is not a reliable change
# signal. Use the GitOps signal instead: restart the gateway only when this
# deploy actually advanced the committed desired-state file (or on --force).
DS="$REPO/config/openclaw-desired-state.json5"
DS_REL="config/openclaw-desired-state.json5"
ds_changed=0
if [ "$FORCE" -eq 1 ]; then
  ds_changed=1
elif git diff --name-only "$before" "$after" 2>/dev/null | grep -qx "$DS_REL"; then
  ds_changed=1
fi
CFG="$HOME/.openclaw/openclaw.json"
PREDEPLOY="$HOME/.openclaw/openclaw.json.predeploy"
if [ -f "$DS" ]; then
  # Snapshot the live config before the additive patch so the post-deploy health
  # gate can deterministically roll back (an additive merge cannot be un-merged).
  [ -f "$CFG" ] && cp -f "$CFG" "$PREDEPLOY"
  if openclaw config patch --file "$DS" >>"$LOG" 2>&1; then
    log "applied desired-state config patch"
  else
    log "desired-state patch failed (see log)"
    ds_changed=0
  fi
  if openclaw config validate >>"$LOG" 2>&1; then
    log "config valid"
    # The gateway must restart for plugin/skill enablement to go live, but only
    # when the desired state actually changed in git (avoids disrupting active
    # sessions on every timer tick).
    [ "$ds_changed" -eq 1 ] && changed_units+=("openclaw-gateway.service")
  else
    log "config INVALID after patch (skipping gateway restart)"
  fi
fi

# Restart only affected user units.
gateway_restarted=0
if [ "${#changed_units[@]}" -gt 0 ]; then
  XDG_RUNTIME_DIR="/run/user/$(id -u)"
  export XDG_RUNTIME_DIR
  # de-dupe
  mapfile -t uniq < <(printf '%s\n' "${changed_units[@]}" | sort -u)
  for u in "${uniq[@]}"; do
    systemctl --user daemon-reload 2>>"$LOG" || true
    if systemctl --user restart "$u" 2>>"$LOG"; then
      log "restarted $u"
      [ "$u" = "openclaw-gateway.service" ] && gateway_restarted=1
    fi
  done
fi

# Health gate: if we restarted the gateway, verify it came back. A config change
# that passes `config validate` can still wedge the runtime, so roll back to the
# pre-deploy snapshot (the additive patch cannot be un-merged) and page the owner.
gateway_healthy() {
  systemctl --user is-active --quiet openclaw-gateway.service || return 1
  ss -ltn 2>/dev/null | grep -q '127.0.0.1:18789' || return 1
  timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/18789' 2>/dev/null || return 1
  return 0
}
deploy_alert() {
  local tgt="${OPENCLAW_HEALTH_TG_TARGET:-}"
  [ -z "$tgt" ] && [ -f "$HOME/health-check/target.env" ] && { . "$HOME/health-check/target.env"; tgt="${TARGET:-}"; }
  [ -z "$tgt" ] && [ -f "$HOME/azure-budget/target.env" ] && { . "$HOME/azure-budget/target.env"; tgt="${TARGET:-}"; }
  local bt; bt="$(python3 -c 'import json,os;print((json.load(open(os.path.expanduser("~/.openclaw/openclaw.json"))).get("channels",{}).get("telegram",{}) or {}).get("botToken",""))' 2>/dev/null)"
  [ -n "$bt" ] && [ -n "$tgt" ] && curl -s -m 15 "https://api.telegram.org/bot${bt}/sendMessage" --data-urlencode "chat_id=${tgt}" --data-urlencode "text=OpenClaw GitOps: $1" >/dev/null 2>&1
}
if [ "$gateway_restarted" -eq 1 ]; then
  ok=0; for _ in 1 2 3 4 5 6; do gateway_healthy && { ok=1; break; }; sleep 5; done
  if [ "$ok" -eq 1 ]; then
    log "health gate: gateway healthy after deploy"
  elif [ -f "${PREDEPLOY:-}" ]; then
    log "health gate: gateway UNHEALTHY -> rolling back to pre-deploy config"
    cp -f "$PREDEPLOY" "$CFG"
    systemctl --user restart openclaw-gateway.service 2>>"$LOG" || true
    ok=0; for _ in 1 2 3 4 5 6; do gateway_healthy && { ok=1; break; }; sleep 5; done
    if [ "$ok" -eq 1 ]; then
      log "health gate: rollback recovered the gateway"
      deploy_alert "deploy $after wedged the gateway; auto-rolled-back config and recovered"
    else
      log "health gate: rollback did NOT recover the gateway"
      deploy_alert "deploy $after wedged the gateway AND rollback failed -- needs attention"
    fi
  else
    log "health gate: gateway unhealthy and no rollback snapshot"
    deploy_alert "deploy $after wedged the gateway; no rollback snapshot -- needs attention"
  fi
fi

log "deploy complete at $after"
