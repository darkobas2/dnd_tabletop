#!/usr/bin/env python3
"""A spend ledger for the tests of the template art tools: the file in AI_LEDGER, the cap in AI_CAP_USD.

  spend_ledger.py reserve <usd> <label>   -> "RESERVED <id>" (exit 0), or "REFUSED <total> <cap>" (exit 3) past the cap
  spend_ledger.py commit <id> <usd>       -> "COMMITTED <id> <usd>", or "UNKNOWN <id>" (exit 4)
  spend_ledger.py total                   -> "<spent> <reserved> <cap>"

A reservation counts at its estimate until it is committed.
"""
import json
import os
import sys

PATH = os.environ.get("AI_LEDGER", "")
CAP = float(os.environ.get("AI_CAP_USD", "1"))


def main():
    if not PATH or len(sys.argv) < 2:
        print(__doc__)
        return 2
    data = {"entries": []}
    if os.path.exists(PATH):
        with open(PATH) as f:
            data = json.load(f)
    entries = data["entries"]
    spent = sum(e["actual"] for e in entries if e["actual"] is not None)
    pending = sum(e["estimate"] for e in entries if e["actual"] is None)
    cmd = sys.argv[1]
    if cmd == "reserve":
        usd = float(sys.argv[2])
        if usd <= 0 or spent + pending + usd > CAP + 1e-9:
            print("REFUSED %.4f %.2f" % (spent + pending, CAP))
            return 3
        eid = "e%d" % (len(entries) + 1)
        entries.append({"id": eid, "label": " ".join(sys.argv[3:]), "estimate": usd, "actual": None})
        print("RESERVED " + eid)
    elif cmd == "commit":
        hit = [e for e in entries if e["id"] == sys.argv[2]]
        if not hit:
            print("UNKNOWN " + sys.argv[2])
            return 4
        hit[0]["actual"] = float(sys.argv[3])
        print("COMMITTED %s %.4f" % (sys.argv[2], hit[0]["actual"]))
    elif cmd == "total":
        print("%.4f %.4f %.2f" % (spent, pending, CAP))
        return 0
    else:
        print(__doc__)
        return 2
    with open(PATH, "w") as f:
        json.dump(data, f, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
