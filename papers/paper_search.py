#!/usr/bin/env python3
"""Scientific paper search over free, keyless scholarly APIs.

Sources: OpenAlex, arXiv, Semantic Scholar, Crossref.
Merges + dedupes by DOI/title, ranks, and emits a Markdown report.
Standard library only (urllib, json) - no pip dependencies.

Usage:
  paper_search.py "speculative decoding for LLMs" --limit 8 --from-year 2023 --out report.md
  paper_search.py "attention is all you need" --limit 1
"""
import argparse
import datetime as dt
import json
import os
import re
import sys
import urllib.parse
import urllib.request

TIMEOUT = 25
UA = "openclaw-papers-skill/1.0 (+https://github.com/openclaw/openclaw)"


def _get(url, headers=None):
    req = urllib.request.Request(url, headers={"User-Agent": UA, **(headers or {})})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
        return r.read()


def _get_json(url, headers=None):
    return json.loads(_get(url, headers=headers).decode("utf-8", "replace"))


def norm_doi(doi):
    if not doi:
        return None
    doi = doi.strip().lower()
    doi = re.sub(r"^https?://(dx\.)?doi\.org/", "", doi)
    return doi or None


def norm_title(t):
    return re.sub(r"[^a-z0-9]+", " ", (t or "").lower()).strip()


class Paper:
    __slots__ = ("title", "authors", "year", "doi", "citations", "venue",
                 "abstract", "pdf", "arxiv", "url", "tldr", "sources")

    def __init__(self):
        self.title = None
        self.authors = []
        self.year = None
        self.doi = None
        self.citations = None
        self.venue = None
        self.abstract = None
        self.pdf = None
        self.arxiv = None
        self.url = None
        self.tldr = None
        self.sources = set()

    def key(self):
        return norm_doi(self.doi) or norm_title(self.title)

    def merge(self, other):
        # Fill missing fields; prefer existing non-empty values.
        for f in ("year", "doi", "venue", "abstract", "pdf", "arxiv", "url", "tldr"):
            if not getattr(self, f) and getattr(other, f):
                setattr(self, f, getattr(other, f))
        if (self.citations is None) and (other.citations is not None):
            self.citations = other.citations
        if len(other.authors) > len(self.authors):
            self.authors = other.authors
        self.sources |= other.sources


def reconstruct_abstract(inv):
    if not inv:
        return None
    pos = {}
    for word, idxs in inv.items():
        for i in idxs:
            pos[i] = word
    if not pos:
        return None
    text = " ".join(pos[i] for i in sorted(pos))
    return text[:1200]


def search_openalex(query, limit, from_year):
    out = []
    try:
        params = {"search": query, "per_page": str(limit)}
        mailto = os.environ.get("OPENALEX_MAILTO")
        if mailto:
            params["mailto"] = mailto
        flt = []
        if from_year:
            flt.append(f"from_publication_date:{from_year}-01-01")
        if flt:
            params["filter"] = ",".join(flt)
        url = "https://api.openalex.org/works?" + urllib.parse.urlencode(params)
        data = _get_json(url)
        for w in data.get("results", []):
            p = Paper()
            p.title = w.get("display_name")
            p.year = w.get("publication_year")
            p.doi = w.get("doi")
            p.citations = w.get("cited_by_count")
            p.authors = [a["author"]["display_name"]
                         for a in w.get("authorships", [])[:12]
                         if a.get("author")]
            loc = w.get("primary_location") or {}
            src = loc.get("source") or {}
            p.venue = src.get("display_name")
            oa = w.get("open_access") or {}
            p.pdf = oa.get("oa_url") or (loc.get("pdf_url"))
            p.url = (loc.get("landing_page_url")) or w.get("id")
            p.abstract = reconstruct_abstract(w.get("abstract_inverted_index"))
            if p.title:
                p.sources.add("OpenAlex")
                out.append(p)
    except Exception as e:
        sys.stderr.write(f"[openalex] {e}\n")
    return out


def search_arxiv(query, limit, from_year):
    out = []
    try:
        q = urllib.parse.quote(f"all:{query}")
        url = (f"https://export.arxiv.org/api/query?search_query={q}"
               f"&start=0&max_results={limit}&sortBy=relevance")
        xml = _get(url).decode("utf-8", "replace")
        entries = re.findall(r"<entry>(.*?)</entry>", xml, re.S)
        for e in entries:
            def grab(tag):
                m = re.search(rf"<{tag}>(.*?)</{tag}>", e, re.S)
                return re.sub(r"\s+", " ", m.group(1)).strip() if m else None
            p = Paper()
            p.title = grab("title")
            p.abstract = (grab("summary") or "")[:1200] or None
            published = grab("published")
            if published:
                p.year = int(published[:4])
            p.authors = [re.sub(r"\s+", " ", a).strip()
                         for a in re.findall(r"<name>(.*?)</name>", e, re.S)][:12]
            idm = re.search(r"<id>(.*?)</id>", e, re.S)
            if idm:
                p.url = idm.group(1).strip()
                p.arxiv = p.url
                p.pdf = p.url.replace("/abs/", "/pdf/")
            dm = re.search(r'<arxiv:doi[^>]*>(.*?)</arxiv:doi>', e, re.S)
            if dm:
                p.doi = dm.group(1).strip()
            if from_year and p.year and p.year < from_year:
                continue
            if p.title:
                p.sources.add("arXiv")
                out.append(p)
    except Exception as e:
        sys.stderr.write(f"[arxiv] {e}\n")
    return out


def search_semanticscholar(query, limit, from_year):
    out = []
    try:
        fields = "title,year,abstract,citationCount,authors,openAccessPdf,venue,externalIds,tldr"
        params = {"query": query, "limit": str(limit), "fields": fields}
        if from_year:
            params["year"] = f"{from_year}-"
        url = "https://api.semanticscholar.org/graph/v1/paper/search?" + urllib.parse.urlencode(params)
        data = _get_json(url)
        for w in data.get("data", []) or []:
            p = Paper()
            p.title = w.get("title")
            p.year = w.get("year")
            p.citations = w.get("citationCount")
            p.abstract = (w.get("abstract") or "")[:1200] or None
            p.venue = w.get("venue") or None
            p.authors = [a.get("name") for a in (w.get("authors") or [])[:12] if a.get("name")]
            ids = w.get("externalIds") or {}
            if ids.get("DOI"):
                p.doi = ids["DOI"]
            if ids.get("ArXiv"):
                p.arxiv = f"https://arxiv.org/abs/{ids['ArXiv']}"
            oa = w.get("openAccessPdf") or {}
            p.pdf = oa.get("url")
            tldr = w.get("tldr") or {}
            p.tldr = tldr.get("text")
            if p.title:
                p.sources.add("SemanticScholar")
                out.append(p)
    except Exception as e:
        sys.stderr.write(f"[s2] {e}\n")
    return out


def search_crossref(query, limit, from_year):
    out = []
    try:
        params = {"query.bibliographic": query, "rows": str(limit)}
        if from_year:
            params["filter"] = f"from-pub-date:{from_year}-01-01"
        url = "https://api.crossref.org/works?" + urllib.parse.urlencode(params)
        data = _get_json(url)
        for w in data.get("message", {}).get("items", []):
            p = Paper()
            ttl = w.get("title") or []
            p.title = ttl[0] if ttl else None
            p.doi = w.get("DOI")
            p.citations = w.get("is-referenced-by-count")
            ct = w.get("container-title") or []
            p.venue = ct[0] if ct else None
            issued = (w.get("issued") or {}).get("date-parts") or [[None]]
            if issued and issued[0] and issued[0][0]:
                p.year = issued[0][0]
            p.authors = [f"{a.get('given','')} {a.get('family','')}".strip()
                         for a in (w.get("author") or [])[:12]]
            if w.get("URL"):
                p.url = w["URL"]
            if p.title:
                p.sources.add("Crossref")
                out.append(p)
    except Exception as e:
        sys.stderr.write(f"[crossref] {e}\n")
    return out


def merge(groups):
    merged = {}
    for plist in groups:
        for p in plist:
            k = p.key()
            if not k:
                continue
            if k in merged:
                merged[k].merge(p)
            else:
                merged[k] = p
    items = list(merged.values())

    def rank(p):
        return (len(p.sources), p.citations or 0)
    items.sort(key=rank, reverse=True)
    return items


def to_markdown(query, items, from_year):
    now = dt.datetime.now().strftime("%Y-%m-%d %H:%M")
    lines = [f"# Paper search: {query}", ""]
    meta = f"_{len(items)} result(s) · {now}"
    if from_year:
        meta += f" · from {from_year}"
    meta += " · sources: OpenAlex, arXiv, Semantic Scholar, Crossref_"
    lines += [meta, ""]
    if not items:
        lines += ["No results found. Try broadening the query or removing the year filter."]
        return "\n".join(lines)
    for i, p in enumerate(items, 1):
        authors = ", ".join(p.authors[:8]) + (" et al." if len(p.authors) > 8 else "")
        lines.append(f"## {i}. {p.title}")
        bits = []
        if authors:
            bits.append(f"**Authors:** {authors}")
        meta2 = []
        if p.year:
            meta2.append(f"**Year:** {p.year}")
        if p.citations is not None:
            meta2.append(f"**Citations:** {p.citations}")
        if p.venue:
            meta2.append(f"**Venue:** {p.venue}")
        if meta2:
            bits.append(" · ".join(meta2))
        links = []
        if p.pdf:
            links.append(f"[PDF]({p.pdf})")
        if p.doi:
            links.append(f"[DOI](https://doi.org/{norm_doi(p.doi)})")
        if p.arxiv:
            links.append(f"[arXiv]({p.arxiv})")
        if p.url and not p.doi and not p.arxiv:
            links.append(f"[Link]({p.url})")
        if links:
            bits.append("**Links:** " + " · ".join(links))
        if p.tldr:
            bits.append(f"**TL;DR:** {p.tldr}")
        if p.abstract:
            bits.append(f"**Abstract:** {p.abstract}")
        bits.append(f"_found via: {', '.join(sorted(p.sources))}_")
        for b in bits:
            lines.append("")
            lines.append(b)
        lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="Search scientific papers over free scholarly APIs.")
    ap.add_argument("query")
    ap.add_argument("--limit", type=int, default=8)
    ap.add_argument("--from-year", type=int, default=None)
    ap.add_argument("--out", default=None, help="Write Markdown to this path")
    ap.add_argument("--sources", default="openalex,arxiv,s2,crossref",
                    help="Comma list: openalex,arxiv,s2,crossref")
    args = ap.parse_args()

    per = max(args.limit, 5)
    want = {s.strip() for s in args.sources.split(",")}
    groups = []
    if "openalex" in want:
        groups.append(search_openalex(args.query, per, args.from_year))
    if "arxiv" in want:
        groups.append(search_arxiv(args.query, per, args.from_year))
    if "s2" in want:
        groups.append(search_semanticscholar(args.query, per, args.from_year))
    if "crossref" in want:
        groups.append(search_crossref(args.query, per, args.from_year))

    items = merge(groups)[: args.limit]
    md = to_markdown(args.query, items, args.from_year)

    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(md)
        print(args.out)
    else:
        sys.stdout.write(md + "\n")


if __name__ == "__main__":
    main()
