---
name: papers
description: Find scientific papers via free scholarly APIs (arXiv, OpenAlex, Semantic Scholar, Crossref), compile a cited Markdown report, and deliver it to chat as a .md document.
---

# Papers (scientific paper finder)

Use this skill when the user asks you to find scientific/academic papers,
look up a specific paper, gather literature on a topic, or "research papers
on X". It queries free, keyless scholarly APIs, compiles a clean cited
Markdown report, and delivers it back to the chat (Telegram) as a `.md`
document.

This is paper-precise lookup. For broad multi-source synthesis prose, the
`research` skill is the better tool; the two compose well.

## Tool

A helper script does all API work (stdlib only, no keys):

```
~/.openclaw/workspace/skills/papers/paper_search.py "<query>" [--limit N] [--from-year YYYY] [--out FILE.md] [--sources openalex,arxiv,s2,crossref]
```

- Sources merged + deduped by DOI/title, ranked by source-agreement then citations.
- Each result includes title, authors, year, citations, venue, PDF/DOI/arXiv links, TL;DR (when available), and abstract.
- One API failing never fails the run (best-effort per source).

## Workflow

### 1. Parse the request
- Extract the topic/title and any constraints: recency ("since 2023" -> `--from-year 2023`), count ("top 5" -> `--limit 5`), or field hints.
- For a specific known paper (e.g. "the original BERT paper"), use the title as the query with `--limit 3`.
- Default `--limit 8` for topic searches.
- For CS/ML/physics topics, arXiv + Semantic Scholar are strongest; for biomedical, prefer OpenAlex + Crossref. The default (all four) is fine in most cases.

### 2. Run the search and write the report
Write the report into the drafts area (never into OneDrive/Google Drive):

```bash
mkdir -p ~/claw-drafts/papers
python3 ~/.openclaw/workspace/skills/papers/paper_search.py "<query>" \
  --limit 8 --out ~/claw-drafts/papers/<YYYY-MM-DD>-<slug>.md
```

Use `exec` to run it. The script prints the output path on success.

### 3. Review and (optionally) enrich
- Read the generated file. If a key paper is missing, run one more focused query (for example the exact title, or add `--from-year`).
- If the user wants the actual PDFs, download open-access PDFs (the `PDF` links) into `~/claw-papers/` with `exec` (create the dir; do not put them in OneDrive/Google Drive, which are read-only). Only download open-access links; never bypass paywalls.

### 4. Deliver to chat
Send the report to the requesting Telegram chat with the `message` tool,
attaching the file as a document and a short text summary:

- `message(action: "send", content: "<one-line summary + top 1-2 titles; full list attached>", path: "~/claw-drafts/papers/<YYYY-MM-DD>-<slug>.md")`
- The `path` field attaches the local file; Telegram delivers `.md` as a document.
- Keep `content` short (well under Telegram limits); detail lives in the attached file.
- If attaching the document fails, fall back to posting the top results as text plus the file path, and report the delivery error.

### 5. Email the report (only when explicitly asked)
Telegram is the default delivery. **Only** when the user explicitly asks to
email the report (e.g. "email me this", "send it to my inbox") also send it as a
formatted HTML newsletter with the shared mailer:

```bash
python3 ~/.openclaw/workspace/bin/claw-email.py \
  --subject "Papers: <topic>" \
  --byline "OpenClaw Papers" \
  --title "Papers: <topic>" \
  --md-file ~/claw-drafts/papers/<YYYY-MM-DD>-<slug>.md \
  --file ~/claw-drafts/papers/<YYYY-MM-DD>-<slug>.md
```

- The report Markdown becomes the styled HTML email body; `--file` includes the
  raw `.md` as an attachment so the user keeps the source.
- Recipient + account default from `~/.config/openclaw/mail.env`; pass `--to` to
  override. Add `--dry-run` to preview the rendered HTML without sending.
- Never email unprompted, and only email the report you just produced.

## Notes
- All sources are free and need no API key.
- Prefer primary sources; always include the link so the user can open the paper.
- State the access date (the script stamps the report with generation time).
- Do not fabricate papers, DOIs, or citation counts. If the script returns nothing, say so and suggest a broader query rather than inventing results.
- Respect the workspace rules: write only to `~/claw-drafts/` (reports) and `~/claw-papers/` (PDFs); never write into OneDrive or Google Drive.
