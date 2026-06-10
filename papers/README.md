# Papers — scientific paper finder (OpenClaw skill)

A focused OpenClaw workspace skill that finds scientific papers via free,
keyless scholarly APIs, compiles a cited Markdown report, and delivers it to
chat (Telegram) as a `.md` document.

## Files

- `SKILL.md` — the skill the agent loads (instructions + delivery flow).
- `paper_search.py` — stdlib-only helper (no pip deps, no API keys).

## Sources (all free, no key)

OpenAlex, arXiv, Semantic Scholar, Crossref. Results are merged and
deduplicated by DOI/title, ranked by source agreement then citation count.
Each result includes title, authors, year, citations, venue, PDF/DOI/arXiv
links, TL;DR (when available), and abstract.

## Install (on the VM)

```bash
mkdir -p ~/.openclaw/workspace/skills/papers
cp SKILL.md paper_search.py ~/.openclaw/workspace/skills/papers/
openclaw skills list | grep papers   # should show "ready"
```

Workspace skills are the highest-precedence skill root and are hot-reloaded.

## Use

```bash
python3 ~/.openclaw/workspace/skills/papers/paper_search.py "speculative decoding LLMs" \
  --limit 8 --from-year 2023 --out ~/claw-drafts/papers/specdec.md
```

Flags: `--limit N`, `--from-year YYYY`, `--out FILE.md`,
`--sources openalex,arxiv,s2,crossref`.

From Telegram, just ask: "find the original BERT paper" or "recent papers on
retrieval-augmented generation". The agent runs the search, writes the report
to `~/claw-drafts/papers/`, and replies with the `.md` attached.

## Notes

- Semantic Scholar's keyless tier can rate-limit (HTTP 429); it is best-effort
  and the other three sources cover the gap.
- Reports are written to `~/claw-drafts/`; open-access PDFs (if downloaded) go
  to `~/claw-papers/`. The skill never writes into the read-only OneDrive or
  Google Drive mounts and never bypasses paywalls.
