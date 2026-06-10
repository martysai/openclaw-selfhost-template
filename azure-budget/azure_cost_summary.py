#!/usr/bin/env python3
"""Azure month-to-date cost summary via the VM's Managed Identity.

Mints a Managed Identity token from IMDS (no az CLI, no stored secret) and
queries the Azure Cost Management API for actual month-to-date cost, grouped by
service. Prints a compact summary and a run-rate projection against a budget.

With --emit it writes the summary to --out for the OpenClaw messenger to send.
Exit code 0 always (so the scheduler treats "could not fetch" as non-fatal and
logs it); the summary text states any error.

Env / args:
  --subscription <id>   (default: read from IMDS instance metadata)
  --budget <usd>        monthly budget for the % line (default 150)
  --out <path>          write the summary text here (for the messenger)
  --threshold <pct>     only emit if projected spend >= this % of budget
                        (default 0 = always). Lets the scheduler stay quiet
                        until spend is interesting.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone

IMDS = "http://169.254.169.254/metadata"
MGMT = "https://management.azure.com"


def imds_get(path, params):
    from urllib.parse import urlencode
    url = "%s%s?%s" % (IMDS, path, urlencode(params))
    req = urllib.request.Request(url, headers={"Metadata": "true"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode("utf-8"))


def get_token():
    for _ in range(5):
        try:
            d = imds_get("/identity/oauth2/token", {
                "api-version": "2018-02-01",
                "resource": MGMT + "/",
            })
            return d["access_token"]
        except urllib.error.HTTPError as e:
            if e.code == 429:
                time.sleep(2)
                continue
            raise
    raise RuntimeError("IMDS token unavailable")


def get_subscription():
    try:
        d = imds_get("/instance/compute", {"api-version": "2021-02-01"})
        return d.get("subscriptionId")
    except Exception:
        return None


def cost_query(token, sub):
    url = "%s/subscriptions/%s/providers/Microsoft.CostManagement/query?api-version=2023-03-01" % (MGMT, sub)
    body = {
        "type": "ActualCost",
        "timeframe": "MonthToDate",
        "dataset": {
            "granularity": "None",
            "aggregation": {"totalCost": {"name": "Cost", "function": "Sum"}},
            "grouping": [{"type": "Dimension", "name": "ServiceName"}],
        },
    }
    req = urllib.request.Request(
        url, data=json.dumps(body).encode("utf-8"),
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
        method="POST",
    )
    for _ in range(4):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:
            if e.code == 429 or 500 <= e.code < 600:
                time.sleep(3)
                continue
            raise RuntimeError("cost query HTTP %d: %s" % (e.code, e.read().decode("utf-8")[:300]))
    raise RuntimeError("cost query failed after retries")


def arg(name, default=None):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


def main():
    budget = float(arg("--budget", "150"))
    threshold = float(arg("--threshold", "0"))
    out = arg("--out")
    sub = arg("--subscription") or get_subscription()

    now = datetime.now(timezone.utc)
    day = now.day

    try:
        token = get_token()
        if not sub:
            raise RuntimeError("no subscription id")
        data = cost_query(token, sub)
        cols = [c["name"] for c in data["properties"]["columns"]]
        rows = data["properties"]["rows"]
        ci = cols.index("Cost")
        si = cols.index("ServiceName") if "ServiceName" in cols else None
        cur = cols.index("Currency") if "Currency" in cols else None
        currency = rows[0][cur] if (rows and cur is not None) else "USD"
        total = sum(float(r[ci]) for r in rows) if rows else 0.0
        by_service = sorted(
            ((r[si] if si is not None else "?", float(r[ci])) for r in rows),
            key=lambda x: x[1], reverse=True,
        )[:6] if rows else []
    except Exception as exc:  # noqa: BLE001 - report cleanly, never crash the scheduler
        msg = "Azure budget check: could not fetch cost (%s)" % exc
        sys.stderr.write(msg + "\n")
        if out:
            open(out, "w", encoding="utf-8").write(msg + "\n")
        return 0

    projected = (total / day * 30) if day else total
    pct = (projected / budget * 100) if budget else 0

    lines = []
    lines.append("Azure spend - %s" % now.strftime("%Y-%m-%d"))
    lines.append("Month-to-date: %.2f %s (day %d)" % (total, currency, day))
    lines.append("Projected month: %.2f %s  (%.0f%% of %.0f budget)" % (projected, currency, pct, budget))
    if by_service:
        lines.append("Top services:")
        for name, cost in by_service:
            if cost > 0:
                lines.append("  - %s: %.2f" % (name, cost))
    if pct >= 90:
        lines.append("WARNING: projected to exceed 90% of budget.")
    summary = "\n".join(lines)

    print(summary)

    if out and projected >= budget * threshold / 100.0:
        open(out, "w", encoding="utf-8").write(summary + "\n")
    elif out:
        # below threshold: leave no file so the messenger stays quiet
        if os.path.exists(out):
            os.remove(out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
