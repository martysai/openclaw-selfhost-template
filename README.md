# OpenClaw Azure self-host template

<p align="center">
  <img src="assets/openclaw-azure-logo.png" alt="Azure and OpenClaw self-hosting logo" width="520">
</p>

A sanitized, history-free template for running **OpenClaw on Microsoft Azure** —
centered on a small Azure Linux VM, Bicep-managed infrastructure, a pull-based
GitOps workflow, optional GitHub coding access, optional Discord/email digests,
health checks, and conservative cloud-drive guardrails.

Use this repository as a starting point for an **Azure + OpenClaw self-hosting
setup**, not as a generic all-cloud deployment framework. Most examples assume
Ubuntu on Azure, Azure-managed identity where useful, and private access through
Tailscale or similarly restricted networking.

This repository is intentionally **not** a verbatim copy of a private deployment.
It uses placeholders for domains, users, Azure resources, GitHub owners, chat
ids, and email accounts. Secrets must stay outside git.

## What is included

| Area | Path | Purpose |
| --- | --- | --- |
| Azure VM IaC | `infra/` | Bicep sketch for managing an existing Azure VM in place |
| Pull-based deploy | `automation/` | VM-side GitOps timer that pulls this repo and reconciles scripts/config |
| OpenClaw desired state | `config/` | Additive config patch examples and plugin setup notes |
| Runtime hardening | `systemd/` | Example gateway memory limits for small VMs |
| Health checks | `health-check/` | User-systemd watchdog and Telegram-compatible alerts |
| Cloud drives | `cloud-drives/` | Read-only rclone mount examples and safety policy |
| GitHub access | `github-access/` | Hidden-prompt helper for `gh` auth on the VM |
| Digests/email | `scripts/`, `email/`, `systemd/` | Discord-to-email digest pattern and HTML email renderer |
| Azure budget report | `azure-budget/` | Optional Azure cost summary job |
| Crabbox | `crabbox/` | Optional remote test/build execution notes |
| Papers skill | `papers/` | Optional scholarly search/report skill |
| Workspace policy | `workspace/AGENTS.md` | Generic guardrails to append to an OpenClaw workspace |

## What is deliberately excluded

- Real domains, tailnet IPs, public IPs, resource group names, subscription ids,
  Key Vault/storage names, private repo names, chat ids, and personal email
  addresses.
- Personal Microsoft 365/OneDrive Graph routing.
- Personal Claude subscription workflows.
- Financial-analysis workflows and any broker/account-specific automation.
- Backup secrets, restic repository configuration, OAuth token caches, runtime
  SQLite databases, logs, and local OpenClaw config.
- Git history from the private deployment.

## Recommended public-release flow

1. Review every placeholder and decide which examples you actually want public.
2. Initialize a fresh git repository from this directory. Do **not** preserve the
   source repo history.
3. Run the audit commands below.
4. Create a new public repo such as `OWNER/openclaw-selfhost-template`.
5. Push only after the scan is clean.

```bash
git init
git add .
git commit -m "Initial sanitized OpenClaw self-host template"

# Optional if installed
gitleaks detect --source . --no-git --redact

# Simple sanity greps; expand these for your own environment
grep -RInE 'real-domain|real-user|real-email|real-token|subscription-id' . || true
```

## Secrets policy

Never commit:

- `~/.openclaw/openclaw.json`
- OAuth token caches
- `~/.config/gh/hosts.yml`
- SMTP app passwords
- Discord/Telegram tokens
- rclone config containing OAuth refresh tokens
- restic passwords or cloud backup credentials
- runtime DBs/logs/output files

The included `.gitignore` blocks common runtime files, but the policy is more
important than the ignore file: keep secrets in per-user config directories with
`chmod 600`/`chmod 700`, not in the repository.
