#!/usr/bin/env python3
"""Adaptive Discord digest fetcher.

Re-discovers every guild the bot is in and every readable text channel on each
run, so newly added channels and newly joined servers are picked up
automatically. Tracks a per-channel "last seen message id" cursor in SQLite so
each run only collects what is new since the previous digest (the functional
stand-in for "mark as read", which a bot cannot do to a user's account).

Stdlib only (urllib + sqlite3). Reads the bot token from OpenClaw config.
Writes a compact digest input to --out and prints a one-line summary.

Optional ~/discord-digest/exclude.txt: one token per line; any guild id,
channel id, or lowercase channel-name substring listed there is skipped.
"""
import json
import os
import sqlite3
import sys
import time
import urllib.error
import urllib.request

API = "https://discord.com/api/v10"
HOME = os.path.expanduser("~")
DIR = os.path.join(HOME, "discord-digest")
DB = os.path.join(DIR, "digest.sqlite")
CONFIG = os.path.join(HOME, ".openclaw", "openclaw.json")
EXCLUDE_FILE = os.path.join(DIR, "exclude.txt")

TEXT_CHANNEL_TYPES = {0, 5}          # GUILD_TEXT, GUILD_ANNOUNCEMENT
LOOKBACK_HOURS_FIRST_SEEN = 24       # first time a channel is seen, look back this far
MAX_PER_CHANNEL = 80
MAX_TOTAL_MESSAGES = 1500
DISCORD_EPOCH = 1420070400000


def load_token():
    with open(CONFIG, "r", encoding="utf-8") as fh:
        cfg = json.load(fh)
    return cfg["channels"]["discord"]["token"]


def load_excludes():
    out = set()
    if os.path.exists(EXCLUDE_FILE):
        with open(EXCLUDE_FILE, "r", encoding="utf-8") as fh:
            for line in fh:
                t = line.strip().lower()
                if t and not t.startswith("#"):
                    out.add(t)
    return out


def snowflake_for(ms_epoch):
    return str((int(ms_epoch) - DISCORD_EPOCH) << 22)


def api_get(path, token, params=None):
    url = API + path
    if params:
        from urllib.parse import urlencode
        url += "?" + urlencode(params)
    for attempt in range(6):
        req = urllib.request.Request(url, headers={
            "Authorization": "Bot " + token,
            "User-Agent": "OpenClawDigest (https://openclaw.ai, 1.0)",
        })
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            if e.code == 429:
                retry = 1.0
                try:
                    body = json.loads(e.read().decode("utf-8"))
                    retry = float(body.get("retry_after", 1.0))
                except Exception:
                    pass
                time.sleep(min(retry + 0.2, 10))
                continue
            if e.code in (403, 404):
                return None  # no access / gone; skip quietly
            if 500 <= e.code < 600:
                time.sleep(1.5)
                continue
            return None
        except Exception:
            time.sleep(1.0)
            continue
    return None


def init_db():
    os.makedirs(DIR, exist_ok=True)
    con = sqlite3.connect(DB)
    con.execute(
        "CREATE TABLE IF NOT EXISTS cursors ("
        "channel_id TEXT PRIMARY KEY, last_message_id TEXT, updated_at INTEGER)"
    )
    con.commit()
    return con


def get_cursor(con, channel_id):
    row = con.execute(
        "SELECT last_message_id FROM cursors WHERE channel_id = ?", (channel_id,)
    ).fetchone()
    return row[0] if row else None


def set_cursor(con, channel_id, last_message_id):
    con.execute(
        "INSERT INTO cursors (channel_id, last_message_id, updated_at) VALUES (?, ?, ?) "
        "ON CONFLICT(channel_id) DO UPDATE SET last_message_id=excluded.last_message_id, "
        "updated_at=excluded.updated_at",
        (channel_id, last_message_id, int(time.time())),
    )
    con.commit()


def fetch_channel_messages(token, channel_id, after_id):
    collected = []
    cursor = after_id
    while len(collected) < MAX_PER_CHANNEL:
        batch = api_get(
            "/channels/%s/messages" % channel_id, token,
            params={"after": cursor, "limit": 100},
        )
        if not batch:
            break
        batch.sort(key=lambda m: int(m["id"]))  # ascending
        for m in batch:
            collected.append(m)
            cursor = m["id"]
        if len(batch) < 100:
            break
    return collected[:MAX_PER_CHANNEL]


def clean_content(m):
    content = (m.get("content") or "").strip()
    author = (m.get("author") or {}).get("username", "?")
    if not content:
        if m.get("attachments"):
            content = "[attachment: %s]" % ", ".join(
                a.get("filename", "file") for a in m["attachments"]
            )
        elif m.get("embeds"):
            content = "[embed]"
        else:
            return None
    if (m.get("author") or {}).get("bot"):
        return None  # skip other bots' chatter to keep the digest signal-rich
    return author, content


def main():
    out_path = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else os.path.join(DIR, "digest_input.txt")
    token = load_token()
    excludes = load_excludes()
    con = init_db()

    guilds = api_get("/users/@me/guilds", token) or []
    first_seen_after = snowflake_for((time.time() - LOOKBACK_HOURS_FIRST_SEEN * 3600) * 1000)

    total = 0
    sections = []
    stats = {"guilds": 0, "channels_scanned": 0, "channels_with_new": 0}

    for g in guilds:
        gid = g["id"]
        gname = g.get("name") or gid
        if gid.lower() in excludes or gname.lower() in excludes:
            continue
        channels = api_get("/guilds/%s/channels" % gid, token) or []
        text_channels = [c for c in channels if c.get("type") in TEXT_CHANNEL_TYPES]
        guild_lines = []
        stats["guilds"] += 1
        for c in text_channels:
            cid, cname = c["id"], c.get("name", "?")
            if cid.lower() in excludes or any(x in cname.lower() for x in excludes):
                continue
            stats["channels_scanned"] += 1
            cursor = get_cursor(con, cid)
            after = cursor or first_seen_after
            msgs = fetch_channel_messages(token, cid, after)
            if msgs:
                set_cursor(con, cid, msgs[-1]["id"])
            else:
                if not cursor:
                    set_cursor(con, cid, first_seen_after)  # mark seen even if empty
                continue
            rendered = []
            for m in msgs:
                cc = clean_content(m)
                if cc:
                    author, content = cc
                    content = content.replace("\n", " ").strip()
                    if len(content) > 400:
                        content = content[:400] + "…"
                    rendered.append("  - %s: %s" % (author, content))
            if not rendered:
                continue
            stats["channels_with_new"] += 1
            total += len(rendered)
            guild_lines.append("#%s (%d new)" % (cname, len(rendered)))
            guild_lines.extend(rendered)
            if total >= MAX_TOTAL_MESSAGES:
                break
        if guild_lines:
            sections.append("=== Server: %s ===\n%s" % (gname, "\n".join(guild_lines)))
        if total >= MAX_TOTAL_MESSAGES:
            sections.append("[truncated: message cap %d reached]" % MAX_TOTAL_MESSAGES)
            break

    with open(out_path, "w", encoding="utf-8") as fh:
        fh.write("\n\n".join(sections))

    print("guilds=%d channels_scanned=%d channels_with_new=%d new_messages=%d out=%s" % (
        stats["guilds"], stats["channels_scanned"], stats["channels_with_new"], total, out_path,
    ))
    # exit code 10 => nothing new (orchestrator can skip the email)
    sys.exit(0 if total > 0 else 10)


if __name__ == "__main__":
    main()
