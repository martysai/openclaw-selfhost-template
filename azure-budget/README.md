# Azure budget monitor for OpenClaw (Managed Identity -> Telegram)

A self-contained job that reports Azure spend to your Telegram through OpenClaw,
using the VM's **system-assigned Managed Identity** — no stored Azure secret, no
inbound exposure. It runs entirely on the VM.

This is the "propagate the cost alert through OpenClaw" pattern: instead of a
plain Azure email, you get the spend summary in the chat you already use, and it
doubles as a hands-on lesson in **Managed Identity + RBAC + Cost Management API +
OpenClaw messaging + systemd timers**.

## How it works

```
systemd timer (weekly)
  -> run_budget.sh
       -> azure_cost_summary.py
            -> IMDS mints a Managed Identity token (no az CLI, no secret)
            -> POST Azure Cost Management Query API (MonthToDate, by service)
            -> format summary + run-rate projection vs budget
       -> openclaw message send --channel telegram  (to the owner)
```

The gateway is **loopback-only**, so we deliberately do NOT use the usual
Azure Budget -> Action Group -> webhook -> gateway path (that would require
exposing the gateway). Pulling cost from inside the VM keeps everything private.

## Files

| File | Purpose |
| --- | --- |
| `azure_cost_summary.py` | Mint MI token via IMDS, query Cost Management, print/emit summary |
| `run_budget.sh` | Orchestrator: pull cost -> send to Telegram via OpenClaw |
| `azure-budget.service` | systemd oneshot unit |
| `azure-budget.timer` | weekly schedule (Mondays 07:00 UTC) |

## One-time Azure setup

Grant the VM's system-assigned Managed Identity read access to cost data
(subscription scope):

```bash
MI=$(az vm show -g <rg> -n <vm> --query identity.principalId -o tsv)
az role assignment create \
  --assignee-object-id "$MI" --assignee-principal-type ServicePrincipal \
  --role "Cost Management Reader" \
  --scope "/subscriptions/<subId>"
```

Confirm IMDS works on the VM (should print `imds_http=200`):

```bash
curl -s -H Metadata:true --max-time 5 \
  "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https://management.azure.com/" \
  -o /dev/null -w "imds_http=%{http_code}\n"
```

## VM setup

```bash
mkdir -p ~/azure-budget && chmod 700 ~/azure-budget
# copy azure_cost_summary.py + run_budget.sh here, chmod +x

# Telegram target (kept out of git): the chat id the alert is sent to.
umask 077; printf 'TARGET=<your-telegram-chat-id>\n' > ~/azure-budget/target.env

# test (prints only):
python3 ~/azure-budget/azure_cost_summary.py --budget 150
# full run (sends to Telegram):
~/azure-budget/run_budget.sh
```

The Telegram target is resolved from (in order): `--target` flag,
`$OPENCLAW_BUDGET_TG_TARGET`, or `~/azure-budget/target.env`. It is never
hardcoded so no personal chat id lands in git.

## Schedule

```bash
cp azure-budget.{service,timer} ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now azure-budget.timer
systemctl --user list-timers azure-budget.timer
```

Runs weekly (Mondays 07:00 UTC). For a "only warn me near the cap" cadence
instead, run more often with `run_budget.sh --alert-only 90` (stays silent until
projected spend reaches 90% of budget).

## Notes

- Cost figures come from the **Cost Management Query API** (`ActualCost`,
  `MonthToDate`), grouped by service, with a simple linear run-rate projection.
- Exit is always 0 on fetch errors (logged, not fatal) so the timer keeps
  running; the message body states any error.
- No secrets in this folder: the Managed Identity is the credential, and the
  Telegram chat id lives only in the gitignored `target.env`.
