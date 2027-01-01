"""After lines.py: what the few runs of four words are that a driver's texts and its agents' logs share. Prints digests, counts and times, no text."""
import hashlib, json, pathlib, re
root = pathlib.Path("/root/.claude/projects")
def strings(x):
    if isinstance(x, str): yield x
    elif isinstance(x, dict):
        for v in x.values(): yield from strings(v)
    elif isinstance(x, list):
        for v in x: yield from strings(v)
def words(t): return re.findall(r"\w+", t.lower())
def runs(t, n=4):
    w = words(t); return {" ".join(w[i:i+n]) for i in range(len(w)-n+1)}
def events(p):
    for line in p.open():
        try: yield json.loads(line)
        except ValueError: pass
kit = set().union(*(runs(p.read_text()) for p in pathlib.Path("/root/loop-scripts/eval/s7").rglob("*.py")))
for main in sorted(root.glob("*/*.jsonl")):
    logs = sorted((main.with_suffix("") / "subagents").glob("agent-*.jsonl"))
    if not logs: continue
    first, starts, short = {}, set(), []                            # a run of the driver's texts -> when it was first written
    for e in events(main):
        if e.get("type") != "assistant": continue
        for b in e.get("message", {}).get("content", []):
            if b.get("type") == "text":
                for r in runs(b["text"]): first.setdefault(r, e["timestamp"])
                short += [e["timestamp"] for l in b["text"].splitlines() if 0 < len(words(l)) < 5]
            if b.get("type") == "tool_use":
                for s in strings(b.get("input")):
                    if "You are the author in a programming evaluation" in s: starts |= runs(s)
    for r in starts: first.pop(r, None)
    found, begun = {}, {}
    for p in logs:
        for e in events(p):
            if "timestamp" in e: begun.setdefault(p.name, e["timestamp"])
            if e.get("type") == "assistant": continue
            kind = (e.get("attachment") or {}).get("type") or e.get("type", "?")
            for b in strings(e):
                for r in first.keys() & runs(b): found.setdefault(r, []).append((p.name, kind, e.get("timestamp", ""), "samples/" in b or "program.firth" in b))
    print(f"logs {len(logs)}, first begun {min(begun.values())}; lines of the driver with one to four words {len(short)}; runs in common {len(found)}")
    for r, where in found.items():
        names = {w[0] for w in where}
        after = {w[0] for w in where if w[2] and w[2] > first[r]}
        print(f"  {hashlib.sha256(r.encode()).hexdigest()[:8]}: in {len(names)} logs, {len(where)} places {sorted({w[1] for w in where})}; the driver first wrote it at {first[r][:19]}; logs that had it before that {len(names - after)}; "
              f"in a text that names the author's own files {sum(w[3] for w in where)}; stands in the kit's prompt {r in kit}; digits only but for one word {sum(w.isdigit() for w in r.split()) >= 3}")
