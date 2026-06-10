# Email rendering for OpenClaw (digests + research reports)

How OpenClaw turns a Markdown digest/report into a nicely formatted HTML email
that renders across clients, and how the pieces fit together on the VM.

## Components

| Piece | Path (VM) | Role |
| --- | --- | --- |
| Shared mailer | `~/.openclaw/workspace/bin/claw-email.py` | Markdown -> bulletproof HTML + plain-text, then `gog gmail send` |
| Mail config | `~/.config/openclaw/mail.env` | `MAIL_TO`, `MAIL_ACCOUNT` defaults |
| gog keyring | `~/.config/gogcli/keyring.env` | `GOG_KEYRING_PASSWORD` (loaded if not already in env) |
| Discord digest | `~/discord-digest/{run_digest.sh,digest_prompt.txt}` | Fetch -> summarize -> mail via the shared mailer |
| Research skill | `~/.openclaw/workspace/skills/research/SKILL.md` | Telegram default; email step 7 on request |
| Papers skill | `~/.openclaw/workspace/skills/papers/SKILL.md` | Telegram default; email step 5 on request |

Send transport is `gog gmail send` (gogcli v0.21.0), OAuth-authorized for
`gmail.send`. The mailer passes `--body-file` (text) **and** `--body-html-file`
(HTML), so Gmail builds a proper `multipart/alternative` message: clients that
can render HTML show the newsletter, everything else (and accessibility tools)
get the clean text part. `--file` maps to gog's repeatable attachment flag.

## Why HTML email needs a table + inline-CSS layout

Email clients are not browsers. The two that matter here are the worst behaved:

- **Outlook desktop (Windows)** renders with Microsoft Word's engine, not a real
  browser. No flexbox/grid, unreliable `margin`/`padding` on `<div>`,
  `max-width` ignored, background images need VML. The only reliable layout
  primitive is nested `<table>` with `width`/`bgcolor` attributes and inline
  `style=`. We also add `<!--[if mso]>` conditional width guards.
- **Gmail** strips `<head>`/`<style>` in several contexts and **clips messages
  over ~102 KB** ("[Message clipped] View entire message"). So: keep critical
  styles **inline**, and keep the HTML small (our digests render ~5 KB).
- **Data-URI / base64 images are stripped** by Gmail and Outlook. If a hero or
  logo is ever wanted, host it at a public `https://` URL — do not inline it.

The mailer therefore emits a single ~600px centered table with all styles inline
(a small `<head><style>` only carries a mobile `@media` tweak and resets, which
is purely additive). Fonts are web-safe with fallbacks: Arial/Helvetica body,
Georgia serif for the title + section headings (matching the sample newsletter).

## Supported Markdown subset

The mailer is a small, dependency-free renderer (not a full Markdown engine). It
handles exactly what the digest/report prompts produce:

- `## ` / `### ` headings (h2 = blue serif section head; h3 = bold subhead)
- `- ` / `* ` bullets, nested by two-space indentation (server -> channel -> item)
- paragraphs (blank-line separated)
- `[label](https://url)` links, bare `https://` autolinks, `mailto:`
- `**bold**`, `` `inline code` ``

Everything is HTML-escaped; only `http(s)`/`mailto` URLs become links (a
`javascript:` URL renders as plain text). No tables, images, code fences, or raw
HTML — keep prompts within this subset.

## Tooling decision: hand-authored, not MJML

We considered MJML (the industry standard for bulletproof email) and CSS inliners
(juice/premailer). For a single-column newsletter the hand-authored template is
simpler and has **zero runtime dependencies** (important on the ~4 GiB VM): no
Node build step, no `pip` packages. Revisit MJML only if the layout grows into
multi-column / responsive cards where its table-generation pays for itself; a
compiled MJML template could then replace the inline shell in `build_html()`.

## Testing

```bash
# Preview only (writes HTML + text, does not send):
python3 ~/.openclaw/workspace/bin/claw-email.py \
  --subject "test" --byline "OpenClaw Digest" --title "test" \
  --md-file some-report.md --dry-run \
  --out-html /tmp/preview.html --out-txt /tmp/preview.txt
# scp /tmp/preview.html to a laptop and open in a browser.

# Full digest in no-email mode (summarize + render preview, no send):
~/discord-digest/run_digest.sh --in ~/discord-digest/sample_digest_input.txt --no-email
#   -> writes ~/discord-digest/digest_preview.html

# Real send to yourself:
python3 ~/.openclaw/workspace/bin/claw-email.py \
  --subject "[test] digest" --byline "OpenClaw Digest" --title "digest" \
  --md-file some-report.md
```

For true client coverage, send to yourself and open in Gmail web + Outlook
desktop; those two catch ~all real-world rendering issues.

## Notes / gotchas

- The mailer loads `GOG_KEYRING_PASSWORD` from `keyring.env` when it is not
  already in the environment, so it works from the gateway, cron, and agent
  `exec` alike.
- `--read-time` is auto-estimated (~200 wpm) when not supplied; `--date`
  defaults to today in "Weekday, Month D, YYYY" form.
- The monogram badge is the byline initials (e.g. "OpenClaw Digest" -> "OD"),
  drawn with a table cell + `bgcolor` (Outlook ignores `border-radius` and shows
  a square badge, which is fine).
- Old SMTP sender `~/discord-digest/send_email.py` is retired
  (`send_email.py.disabled`); the Gmail app password it used should be revoked.
