# Crabbox on the VM (remote test/exec control plane)

[Crabbox](https://crabbox.sh) leases a remote box, rsyncs your working tree, runs
a command (tests, builds), streams output back, and cleans up. It lets the
4 GiB VM **offload heavy test/compute** to a bigger short-lived machine instead
of running it locally and risking an OOM.

> **No secrets in this folder.** Any broker token or provider key lives only on
> the VM in `~/.config/crabbox/` (and never in git).

---

## 1. Install

Crabbox ships prebuilt binaries. The VM is `linux_amd64`:

```bash
VER=0.26.0
cd /tmp
curl -fsSL -o crabbox.tgz \
  "https://github.com/openclaw/crabbox/releases/download/v${VER}/crabbox_${VER}_linux_amd64.tar.gz"
curl -fsSL -o sums.txt \
  "https://github.com/openclaw/crabbox/releases/download/v${VER}/checksums.txt"
grep linux_amd64.tar.gz sums.txt | sed 's#crabbox_.*_linux_amd64.tar.gz#crabbox.tgz#' | sha256sum -c -
tar xzf crabbox.tgz
sudo install -m 0755 crabbox /usr/local/bin/crabbox
crabbox --version
```

(`brew install openclaw/tap/crabbox` is the macOS path; on Linux use the release
tarball above.)

## 2. Local readiness

```bash
crabbox doctor
```

On this VM the local half is green — `git`, `ssh`, `ssh-keygen`, `rsync`, and the
per-lease SSH key all pass. The only failing check is **provider/broker
credentials**, which is expected until you choose one (below).

---

## 3. Free-tier provider comparison (2026)

Crabbox is just the control plane; the box comes from a provider. Each provider
needs either a broker token or its own API key. For a genuinely **free** setup,
these are the credible options (checked 2026):

| Provider | Free tier | Card? | Crabbox fit | Auth | Verdict |
| --- | --- | --- | --- | --- | --- |
| **Daytona** | **$200** credits + 5 GiB storage (one-time) | No | ssh-lease + native `crabbox-sync` (full rsync) | `DAYTONA_API_KEY` | **Chosen** — best integration, $200 ~= thousands of vCPU-hrs, enough RAM |
| Modal | **$30/mo recurring** | No | delegated `archive-sync` | `modal` py client + token pair | Best *sustainable* free; more setup |
| E2B | $100 once + 100 sandbox-hrs/mo | No | delegated | `E2B_API_KEY` | Free tier is 1 vCPU / **512 MB RAM** — tight for tests |
| Namespace / Sprites | varies | - | ssh-lease + `crabbox-sync` | provider key | Good integration; free terms unclear |
| RunPod | no real free tier (trial/GPU) | Yes | - | - | Skip |
| Cloudflare | needs $5/mo Workers Paid | Yes | delegated | API token | Not free |

Managed cloud (`hetzner`/`aws`/`azure`/`gcp`) is billable and needs a broker URL
or a direct token (e.g. `HCLOUD_TOKEN`); there is no public free OpenClaw broker.

### Chosen: Daytona primary + Modal backup

**Daytona** is the active provider and **verified working end-to-end** (see
[Verified](#verified)); **Modal** is a ready-to-go fallback (its client is
installed and the config switch is one command).

- `~/.config/crabbox/config.yaml` -> `provider: daytona` with
  `daytona.snapshot: daytona-small` (perms `0600`). Daytona **requires a
  snapshot** (base image); without it `crabbox run` errors with
  `requires --daytona-snapshot or daytona.snapshot`. List snapshots via
  `GET https://app.daytona.io/api/snapshots` — `daytona-small/medium/large` and
  `daytonaio/sandbox:<ver>` are the general ones.
- Modal client installed in `~/venvs/modal` (v1.4.3); `crabbox doctor` for modal
  already finds the client and only reports "Token missing".
- Two helpers staged on the VM (both strip secrets from output, store creds only
  in a `0600` env file, inject them into the gateway via a systemd drop-in **and**
  interactive shells, then restart the gateway and run `doctor`):
  - `crabbox-set-key.sh [daytona|modal]` — store a provider's credential(s).
  - `crabbox-use-provider.sh daytona|modal` — flip the active provider (the
    daytona branch keeps the `daytona-small` snapshot).

Set up each provider key (no card, ~2 min each):

```bash
# PRIMARY - Daytona: sign up at https://daytona.io (GitHub OAuth), create an API key.
./crabbox-set-key.sh                  # prompts (hidden) for DAYTONA_API_KEY

# BACKUP - Modal: sign up at https://modal.com (no card), create a token
#   (Settings -> Tokens, or `modal token new`), then:
./crabbox-set-key.sh modal            # prompts (hidden) for MODAL_TOKEN_ID + MODAL_TOKEN_SECRET

# Fail over / switch back anytime:
./crabbox-use-provider.sh modal       # use the backup
./crabbox-use-provider.sh daytona     # back to primary
```

Both keys can coexist; the active provider (config) decides which is used.

## 4. Smoke test

```bash
crabbox run -- echo crabbox-ok        # leases a box, runs, streams, releases
# warm box for repeated runs:
crabbox warmup
crabbox run --id <slug> -- pnpm test:changed
crabbox stop <slug>
```

### Credential-free pipeline check (`crabbox-smoke-localhost.sh`)

To validate the `crabbox run` machinery (sync -> remote exec -> stream -> release)
**without any cloud credential**, use the VM as its own static SSH target:

```bash
./crabbox-smoke-localhost.sh
```

It adds a localhost-authorized SSH key + a throwaway git repo, then runs
`crabbox run -provider ssh -static-host 127.0.0.1 ... -- echo crabbox-ok`.
A successful run prints `crabbox-ok` with `exit=0` and releases the lease. This
proves the install works; a real cloud lease still needs a provider key above.

## 5. Intended remote workflow

1. From Telegram: "clone YOUR_GITHUB_USER/<repo>, prototype X on a branch" (uses the
   GitHub access in `../github-access/`).
2. The agent codes in the checkout on the VM.
3. "run the tests on crabbox" -> `crabbox run -- <test command>` leases a fresh
   box, runs the suite remotely, and streams results back — keeping the small VM
   responsive.

## Status on this VM

- `crabbox` **0.26.0 installed** at `/usr/local/bin/crabbox`; `doctor` all green.
- **Daytona active and verified** — a plain `crabbox run -- echo crabbox-ok`
  provisions a real Daytona sandbox, syncs the repo, runs remotely, and releases.
- **Modal ready as backup** — client installed in `~/venvs/modal`; switch with
  `crabbox-use-provider.sh modal` and set its token via `crabbox-set-key.sh modal`.

### Verified

```text
$ crabbox run -- echo crabbox-ok
leased cbx_b2301760286f slug=tidal-hermit provider=daytona sandbox=c30aac11-...
running on daytona echo crabbox-ok
crabbox-ok
daytona run summary sync=1.234s command=29ms total=2.981s exit=0
```

The lease auto-releases; `crabbox list` and the Daytona sandbox API show **0
non-terminal sandboxes** afterward, so kept boxes do not accrue cost.
