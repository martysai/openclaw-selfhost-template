# GitHub access for OpenClaw

Optional setup for authenticating the GitHub CLI (`gh`) on a self-hosted VM so
OpenClaw can inspect repositories, create branches, push commits, and open PRs
when explicitly requested.

> Tokens are never stored in this repository. `gh` stores credentials under
> `~/.config/gh/hosts.yml` with user-only permissions.

## Recommended token posture

Prefer a fine-grained PAT scoped only to the repositories this VM should manage.
Avoid account-wide classic `repo` tokens unless you intentionally accept that
blast radius.

## Setup

```bash
sudo apt-get update
sudo apt-get install -y gh git
./setup-github.sh
```

Then verify:

```bash
gh auth status
gh api user -q .login
gh repo list OWNER --limit 5
```

## Usage examples

- "clone OWNER/repo, add a failing test for X, push a branch, open a PR"
- "inspect failing checks on OWNER/repo PR 123"

## Security notes

- Revoke tokens from GitHub settings if the VM is compromised.
- Use fine-grained tokens and repository allow-lists where possible.
- Do not add `Co-authored-by` trailers unless the human asks.
