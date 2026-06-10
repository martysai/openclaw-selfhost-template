# Workspace governance policy template

Append or adapt this file into `~/.openclaw/workspace/AGENTS.md` on a self-hosted
OpenClaw VM. It is intentionally generic; customize paths and approval rules for
your own environment.

## Cloud-drive safety

If you mount personal cloud drives with rclone, prefer read-only mounts. Treat
cloud drives as reference material, not a workspace.

Suggested rules:

- Never delete, move, rename-over, truncate, or overwrite cloud-drive files from
  agent code unless the human explicitly approves the exact files and operation.
- Write outputs only to a local drafts directory such as `~/claw-drafts/`.
- If only part of a drive should be searchable, expose that part through a local
  allow-list directory of symlinks such as `~/claw-context/drive/`.
- Do not browse outside the allow-list unless the human names the path.

## External sends and writes

For manual/ad-hoc external actions, require explicit per-action approval:

- emails
- calendar writes
- public posts/comments
- repository deletion/archive/visibility changes
- cloud-drive writes

Scheduled workflows can be automatic only when the human explicitly configures
the workflow scope, recipient/channel, cadence, and content family.

## Repo and file safety

- Prefer reversible cleanup (`trash`, archive, branch backup) over permanent
  deletion.
- Inspect current state before editing systemd units, cron jobs, shell rc files,
  gateway config, nginx config, or other scheduler/config files.
- Keep runtime secrets out of git.
