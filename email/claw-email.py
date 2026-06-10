#!/usr/bin/env python3
"""Render a Markdown digest/report into a bulletproof HTML email and send it
via `gog gmail send` (multipart/alternative: plain-text + HTML).

Zero third-party dependencies (stdlib only) so it runs on the memory-limited
OpenClaw VM without a Node/MJML build step. The HTML uses a single 600px,
table-based, inline-CSS layout that survives Outlook (Word engine) and Gmail.

Typical use:
  claw-email.py --subject "Discord digest - 2026-06-06" \
      --byline "OpenClaw Digest" --title "Discord digest" \
      --md-file digest_output.txt

  claw-email.py --subject "Research: X" --byline "OpenClaw Research" \
      --title "X" --md-file report.md --file report.md   # include source .md

Config (defaults for --to / --account) is read from mail.env:
  MAIL_TO=you@example.com
  MAIL_ACCOUNT=you@example.com        # gog account that holds the gmail.send token

gog's keyring password (GOG_KEYRING_PASSWORD) is taken from the environment, or
loaded from ~/.config/gogcli/keyring.env when not already set, so the sender
works both inside the gateway and from cron / agent exec.
"""
from __future__ import annotations

import argparse
import datetime as _dt
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile

DEFAULT_ACCENT = "#2f5fb0"  # heading / link blue, matches the sample newsletter
MAIL_ENV_DEFAULT = os.path.expanduser("~/.config/openclaw/mail.env")
KEYRING_ENV_DEFAULT = os.path.expanduser("~/.config/gogcli/keyring.env")


# --------------------------------------------------------------------------- #
# small helpers
# --------------------------------------------------------------------------- #
def load_env_file(path: str) -> dict[str, str]:
    """Parse a key=value env file. Missing file -> empty dict."""
    cfg: dict[str, str] = {}
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, val = line.partition("=")
                cfg[key.strip()] = val.strip().strip('"').strip("'")
    except FileNotFoundError:
        pass
    return cfg


def long_date(dt: _dt.date) -> str:
    # "Friday, June 6, 2026" without platform-specific %-d / %#d.
    return f"{dt:%A, %B} {dt.day}, {dt.year}"


def monogram(name: str) -> str:
    parts = [p for p in re.split(r"\s+", name.strip()) if p]
    if not parts:
        return "O"
    if len(parts) == 1:
        return parts[0][0].upper()
    return (parts[0][0] + parts[1][0]).upper()


def attr_escape(url: str) -> str:
    return (
        url.replace("&", "&amp;")
        .replace('"', "&quot;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
    )


def safe_url(url: str) -> str | None:
    u = url.strip()
    low = u.lower()
    if low.startswith(("http://", "https://", "mailto:")):
        return u
    return None


# --------------------------------------------------------------------------- #
# inline markdown -> HTML  (links, bold, code, bare URLs)
# --------------------------------------------------------------------------- #
_INLINE_RE = re.compile(
    r"(?P<link>\[(?P<ltext>[^\]]+)\]\((?P<lurl>[^)\s]+)\))"
    r"|(?P<bold>\*\*(?P<btext>.+?)\*\*)"
    r"|(?P<code>`(?P<ctext>[^`]+)`)"
    r"|(?P<url>https?://[^\s<>()\[\]]+)"
)


def render_inline(text: str, accent: str) -> str:
    out: list[str] = []
    pos = 0
    link_style = f"color:{accent};text-decoration:underline;"
    for m in _INLINE_RE.finditer(text):
        out.append(html.escape(text[pos : m.start()]))
        if m.group("link"):
            url = safe_url(m.group("lurl"))
            label = html.escape(m.group("ltext"))
            if url:
                out.append(
                    f'<a href="{attr_escape(url)}" style="{link_style}">{label}</a>'
                )
            else:
                out.append(label)
        elif m.group("bold"):
            out.append(f"<strong>{html.escape(m.group('btext'))}</strong>")
        elif m.group("code"):
            out.append(
                '<code style="font-family:Consolas,Menlo,monospace;font-size:13px;'
                'background:#f3f4f6;padding:1px 4px;border-radius:3px;">'
                f"{html.escape(m.group('ctext'))}</code>"
            )
        elif m.group("url"):
            url = m.group("url")
            out.append(
                f'<a href="{attr_escape(url)}" style="{link_style}">'
                f"{html.escape(url)}</a>"
            )
        pos = m.end()
    out.append(html.escape(text[pos:]))
    return "".join(out)


def strip_inline(text: str) -> str:
    """Markdown inline -> readable plain text (for the text/plain part)."""

    def repl(m: re.Match[str]) -> str:
        if m.group("link"):
            url = safe_url(m.group("lurl"))
            return f"{m.group('ltext')} ({url})" if url else m.group("ltext")
        if m.group("bold"):
            return m.group("btext")
        if m.group("code"):
            return m.group("ctext")
        return m.group("url") or ""

    return _INLINE_RE.sub(repl, text)


# --------------------------------------------------------------------------- #
# block markdown -> HTML
# --------------------------------------------------------------------------- #
_LIST_RE = re.compile(r"^(\s*)[-*]\s+(.*)$")
_HEAD_RE = re.compile(r"^(#{1,6})\s+(.*)$")


def _build_list_tree(items: list[tuple[int, str]]) -> list[dict]:
    root: list[dict] = []
    stack: list[tuple[int, list[dict]]] = [(-1, root)]
    for indent, txt in items:
        while len(stack) > 1 and indent <= stack[-1][0]:
            stack.pop()
        node = {"text": txt, "children": []}
        stack[-1][1].append(node)
        stack.append((indent, node["children"]))
    return root


def _render_list(tree: list[dict], accent: str, top: bool = True) -> str:
    margin = "0 0 12px 0" if top else "6px 0 0 0"
    parts = [f'<ul style="margin:{margin};padding-left:22px;">']
    for node in tree:
        inner = render_inline(node["text"], accent)
        child = (
            _render_list(node["children"], accent, top=False)
            if node["children"]
            else ""
        )
        parts.append(f'<li style="margin:0 0 6px 0;">{inner}{child}</li>')
    parts.append("</ul>")
    return "".join(parts)


def markdown_to_html_body(md: str, accent: str) -> str:
    lines = md.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    blocks: list[str] = []
    para: list[str] = []

    def flush_para() -> None:
        if para:
            blocks.append(
                '<p style="margin:0 0 12px 0;">'
                + render_inline(" ".join(para), accent)
                + "</p>"
            )
            para.clear()

    i = 0
    while i < len(lines):
        raw = lines[i]
        stripped = raw.strip()
        if not stripped:
            flush_para()
            i += 1
            continue
        mh = _HEAD_RE.match(stripped)
        if mh:
            flush_para()
            level = len(mh.group(1))
            text = render_inline(mh.group(2), accent)
            if level <= 2:
                blocks.append(
                    "<h2 style=\"font-family:Georgia,'Times New Roman',serif;"
                    f"font-size:19px;font-weight:bold;color:{accent};"
                    'margin:22px 0 8px 0;">' + text + "</h2>"
                )
            else:
                blocks.append(
                    '<h3 style="font-family:Arial,Helvetica,sans-serif;'
                    "font-size:15px;font-weight:bold;color:#1a1a1a;"
                    'margin:16px 0 6px 0;">' + text + "</h3>"
                )
            i += 1
            continue
        ml = _LIST_RE.match(raw)
        if ml:
            flush_para()
            items: list[tuple[int, str]] = []
            while i < len(lines):
                m2 = _LIST_RE.match(lines[i])
                if not m2:
                    break
                indent = len(m2.group(1).expandtabs(2))
                items.append((indent, m2.group(2)))
                i += 1
            blocks.append(_render_list(_build_list_tree(items), accent))
            continue
        para.append(stripped)
        i += 1
    flush_para()
    return "\n".join(blocks)


# --------------------------------------------------------------------------- #
# full HTML document
# --------------------------------------------------------------------------- #
def build_html(
    *,
    title: str,
    byline: str,
    date_str: str,
    read_time: str,
    body_html: str,
    preheader: str,
    accent: str,
) -> str:
    t = html.escape(title)
    b = html.escape(byline)
    mono = html.escape(monogram(byline))
    d = html.escape(date_str)
    rt = html.escape(read_time)
    pre = html.escape(preheader)
    footer = f"Generated by OpenClaw &middot; {d}"
    return f"""<!DOCTYPE html>
<html lang="en" xmlns="http://www.w3.org/1999/xhtml" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="X-UA-Compatible" content="IE=edge">
<!--[if mso]><xml><o:OfficeDocumentSettings><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml><![endif]-->
<title>{t}</title>
<style>
  body{{margin:0;padding:0;background:#f2f3f5;}}
  table{{border-collapse:collapse;}}
  img{{border:0;line-height:100%;outline:none;text-decoration:none;}}
  a{{color:{accent};}}
  @media only screen and (max-width:620px){{
    .container{{width:100% !important;}}
    .px{{padding-left:22px !important;padding-right:22px !important;}}
  }}
</style>
</head>
<body style="margin:0;padding:0;background:#f2f3f5;">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;mso-hide:all;">{pre}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#f2f3f5;">
 <tr><td align="center" style="padding:24px 12px;">
  <!--[if mso]><table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0"><tr><td><![endif]-->
  <table role="presentation" class="container" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px;background:#ffffff;border:1px solid #e3e5e8;border-radius:8px;">
    <tr><td class="px" style="padding:28px 40px 0 40px;">
      <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
        <td width="40" align="center" valign="middle" bgcolor="{accent}" style="width:40px;height:40px;border-radius:20px;color:#ffffff;font-family:Arial,Helvetica,sans-serif;font-size:17px;font-weight:bold;">{mono}</td>
        <td style="padding-left:12px;vertical-align:middle;font-family:Arial,Helvetica,sans-serif;">
          <div style="font-size:14px;font-weight:bold;color:#1a1a1a;">{b}</div>
          <div style="font-size:12px;color:#6b7177;">{d} &middot; {rt}</div>
        </td>
      </tr></table>
    </td></tr>
    <tr><td class="px" style="padding:22px 40px 4px 40px;font-family:Georgia,'Times New Roman',serif;font-size:27px;line-height:1.25;font-weight:bold;color:#111111;">{t}</td></tr>
    <tr><td class="px" style="padding:8px 40px 28px 40px;font-family:Arial,Helvetica,sans-serif;font-size:15px;line-height:1.6;color:#2b2f33;">
{body_html}
    </td></tr>
    <tr><td class="px" style="padding:16px 40px 26px 40px;border-top:1px solid #ececec;font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#9aa0a6;">{footer}</td></tr>
  </table>
  <!--[if mso]></td></tr></table><![endif]-->
 </td></tr>
</table>
</body></html>"""


def build_plain_text(
    *, title: str, byline: str, date_str: str, read_time: str, md: str
) -> str:
    header = f"{byline} - {date_str} - {read_time}\n\n{title}\n{'=' * len(title)}\n\n"
    return header + strip_inline(md).strip() + "\n\n--\nGenerated by OpenClaw\n"


def estimate_read_time(md: str) -> str:
    words = len(re.findall(r"\w+", md))
    minutes = max(1, round(words / 200))
    return f"{minutes} min read"


def first_sentence(md: str, limit: int = 140) -> str:
    text = re.sub(r"\s+", " ", strip_inline(md)).strip()
    text = re.sub(r"^(TL;DR:?\s*)", "", text, flags=re.IGNORECASE)
    return text[:limit].rstrip()


# --------------------------------------------------------------------------- #
# gog send
# --------------------------------------------------------------------------- #
def resolve_gog() -> str:
    return shutil.which("gog") or os.path.expanduser("~/.local/bin/gog")


def send_via_gog(
    *,
    subject: str,
    to: str,
    txt_path: str,
    html_path: str,
    account: str | None,
    from_addr: str | None,
    files: list[str],
) -> int:
    env = dict(os.environ)
    if not env.get("GOG_KEYRING_PASSWORD"):
        env.update(load_env_file(KEYRING_ENV_DEFAULT))
    cmd = [
        resolve_gog(),
        "gmail",
        "send",
        "--subject",
        subject,
        "--to",
        to,
        "--body-file",
        txt_path,
        "--body-html-file",
        html_path,
    ]
    if account:
        cmd += ["--account", account]
    if from_addr:
        cmd += ["--from", from_addr]
    for f in files:
        cmd += ["--attach", os.path.expanduser(f)]
    proc = subprocess.run(cmd, env=env, capture_output=True, text=True)
    if proc.stdout.strip():
        sys.stdout.write(proc.stdout)
    if proc.returncode != 0:
        sys.stderr.write(proc.stderr or "gog gmail send failed\n")
    return proc.returncode


# --------------------------------------------------------------------------- #
# main
# --------------------------------------------------------------------------- #
def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Render + send an HTML email digest.")
    ap.add_argument("--subject", required=True)
    ap.add_argument("--md-file", default="-", help="markdown body file ('-' = stdin)")
    ap.add_argument("--title", default=None)
    ap.add_argument("--byline", default="OpenClaw")
    ap.add_argument("--date", default=None, help="header date (default: today)")
    ap.add_argument("--read-time", default=None)
    ap.add_argument("--to", default=None)
    ap.add_argument("--account", default=None)
    ap.add_argument("--from", dest="from_addr", default=None)
    ap.add_argument(
        "--file",
        dest="files",
        action="append",
        default=[],
        help="extra file to include as an email attachment (repeatable)",
    )
    ap.add_argument("--config", default=MAIL_ENV_DEFAULT)
    ap.add_argument("--accent", default=DEFAULT_ACCENT)
    ap.add_argument("--out-html", default=None)
    ap.add_argument("--out-txt", default=None)
    ap.add_argument(
        "--dry-run",
        action="store_true",
        help="render HTML + text and print paths; do not send",
    )
    args = ap.parse_args(argv)

    if args.md_file == "-":
        md = sys.stdin.read()
    else:
        with open(os.path.expanduser(args.md_file), "r", encoding="utf-8") as fh:
            md = fh.read()
    md = md.strip()
    if not md:
        sys.stderr.write("empty markdown body; nothing to send\n")
        return 2

    cfg = load_env_file(os.path.expanduser(args.config))
    to = args.to or cfg.get("MAIL_TO", "")
    account = args.account or cfg.get("MAIL_ACCOUNT") or None
    title = args.title or args.subject
    date_str = args.date or long_date(_dt.date.today())
    read_time = args.read_time or estimate_read_time(md)
    accent = args.accent

    body_html = markdown_to_html_body(md, accent)
    doc = build_html(
        title=title,
        byline=args.byline,
        date_str=date_str,
        read_time=read_time,
        body_html=body_html,
        preheader=first_sentence(md),
        accent=accent,
    )
    text = build_plain_text(
        title=title,
        byline=args.byline,
        date_str=date_str,
        read_time=read_time,
        md=md,
    )

    html_path = args.out_html or os.path.join(
        tempfile.gettempdir(), "claw-email.html"
    )
    txt_path = args.out_txt or os.path.join(tempfile.gettempdir(), "claw-email.txt")
    with open(html_path, "w", encoding="utf-8") as fh:
        fh.write(doc)
    with open(txt_path, "w", encoding="utf-8") as fh:
        fh.write(text)

    if args.dry_run:
        sys.stdout.write(
            f"rendered (dry-run):\n  HTML: {html_path}\n  TEXT: {txt_path}\n"
        )
        return 0

    if not to:
        sys.stderr.write("no recipient (set --to or MAIL_TO in mail.env)\n")
        return 2

    rc = send_via_gog(
        subject=args.subject,
        to=to,
        txt_path=txt_path,
        html_path=html_path,
        account=account,
        from_addr=args.from_addr,
        files=args.files,
    )
    if rc == 0:
        sys.stdout.write(f"sent to {to}\n")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
