#!/usr/bin/env bash
# Authenticate gh on the VM and wire git identity. Token is read at a hidden
# prompt and never printed.
set -euo pipefail

if ! command -v gh >/dev/null 2>&1; then
  echo "gh is not installed. Install it first." >&2
  exit 1
fi

read -rp "Git user.name [Your Name]: " GIT_NAME
GIT_NAME="${GIT_NAME:-Your Name}"
read -rp "Git user.email [you@example.com]: " GIT_EMAIL
GIT_EMAIL="${GIT_EMAIL:-you@example.com}"
read -rsp "Paste GitHub token: " TOKEN; echo
if [ -z "${TOKEN:-}" ]; then echo "No token entered, aborting." >&2; exit 1; fi

printf '%s' "$TOKEN" | gh auth login --hostname github.com --git-protocol https --with-token
unset TOKEN

gh auth setup-git
git config --global user.name "$GIT_NAME"
git config --global user.email "$GIT_EMAIL"

echo "---- verify ----"
gh auth status 2>&1 | sed -E 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]+/TOKEN_REDACTED/g'
echo "Logged in as: $(gh api user -q .login)"
