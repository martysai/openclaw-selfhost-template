# Gateway health watchdog

A systemd user timer that probes the OpenClaw gateway every few minutes, **self-heals**
(restarts a down/crash-looped/unresponsive gateway), and **pages the owner over Telegram**
when it cannot recover.

## Why, on top of `Restart=always`

The gateway unit already has `Restart=always`, but two failure modes slip through:

- a crash-loop past `StartLimitBurst` leaves the unit `failed` — systemd stops retrying;
- an "up but unresponsive" gateway (hung listener / event-loop stall) never exits, so
  `Restart=` never triggers.

This watchdog covers both, and its alert path uses the **Telegram Bot API directly**
(`curl`), independent of the gateway — so a fully-down gateway can still send the page.

## Copilot encrypted-reasoning 400 — two-layer fix

A GitHub Copilot token re-warm invalidates the GPT-5 encrypted reasoning blobs stored
in a session, and OpenClaw's built-in retry only matches the OpenAI literal
`invalid_encrypted_content` (not Copilot's "could not be verified / decrypted") — so
every turn 400s terminally. Two layers fix this:

1. **Primary (inline):** `automation/patch-openclaw.sh` broadens OpenClaw's matcher so
   its native strip-and-retry fires inline — the user never sees the error. Idempotent,
   re-applied by the GitOps reconciler after any `openclaw` update.
2. **Backstop:** `heal-encrypted.sh` (below) strips the blobs + restarts if the error
   ever slips through (e.g., before the patch re-applies post-update).

## Files

| File | Purpose |
| --- | --- |
| `run_health.sh` | Probe (active + listening + TCP connect) -> restart -> re-probe -> alert |
| `heal-encrypted.sh` | Auto-heals the Copilot "encrypted content could not be verified" 400 (strips unverifiable encrypted reasoning blobs from session transcripts, then restarts). Invoked by `run_health.sh`. |
| `alert.sh` | Reusable Telegram pager (used by the watchdog, systemd `OnFailure`, and the heal) |
| `openclaw-health.service` | oneshot that runs the probe |
| `openclaw-health.timer` | every 4 min (`OnUnitActiveSec=4min`) |

## Telegram target

Not hardcoded. Resolved (in order) from `OPENCLAW_HEALTH_TG_TARGET`,
`~/health-check/target.env` (`TARGET=<chatId>`), then `~/azure-budget/target.env`.
The bot token is read from the live `~/.openclaw/openclaw.json` and never printed.

## One-time install on the VM

```bash
# files are synced to ~/health-check by the GitOps reconciler
ln -sf ~/health-check/openclaw-health.service ~/.config/systemd/user/openclaw-health.service
ln -sf ~/health-check/openclaw-health.timer   ~/.config/systemd/user/openclaw-health.timer
systemctl --user daemon-reload
systemctl --user enable --now openclaw-health.timer
# optional: a dedicated target, else it reuses ~/azure-budget/target.env
printf 'TARGET=<chatId>\n' > ~/health-check/target.env
```
