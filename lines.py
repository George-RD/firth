import json, pathlib, re
root = pathlib.Path("/root/.claude/projects")
def strings(x):
    if isinstance(x, str): yield x
    elif isinstance(x, dict):
        for v in x.values(): yield from strings(v)
    elif isinstance(x, list):
        for v in x: yield from strings(v)
def words(t): return re.findall(r"\w+", t.lower())
def runs(t, n=4):
    w = words(t); return {" ".join(w[i:i+n]) for i in range(len(w)-n+1)} if len(w) >= n else ({" ".join(w)} if w else set())
def events(p):
    for line in p.open():
        try: yield json.loads(line)
        except ValueError: pass
for main in sorted(root.glob("*/*.jsonl")):
    logs = sorted((main.with_suffix("") / "subagents").glob("agent-*.jsonl"))
    if not logs: continue
    lines, starts = [], set()
    for e in events(main):
        if e.get("type") != "assistant": continue
        for b in e.get("message", {}).get("content", []):
            if b.get("type") == "text": lines.append(b["text"])
            if b.get("type") == "tool_use":
                for s in strings(b.get("input")):
                    if "You are the author in a programming evaluation" in s: starts |= runs(s)
    mine = set().union(*map(runs, lines)) if lines else set()
    mine -= starts
    hit, control, where = [], 0, {}
    for p in logs:
        seen = set()
        for e in events(p):
            said = e.get("type") == "assistant"
            r = set().union(*map(runs, strings(e))) if e else set()
            seen |= r
            n = 0 if said else len(mine & r)
            if n:
                k = e.get("type", "?") + ":" + str((e.get("attachment") or {}).get("type", "tool result" if "toolUseResult" in e else "first or other"))
                where.setdefault(k, {}).setdefault(p.name[-9:-6], 0); where[k][p.name[-9:-6]] += n
        control += bool(starts & seen)
    print(f"texts of the driver {len(lines)}, runs of 4 words {len(mine)}, logs of agents {len(logs)}, logs with the start message (control) {control}")
    for k, v in where.items(): print(f"  {k}: in {len(v)} logs, {sum(v.values())} runs in all, most in one {max(v.values())}")
    # the whole lines, 5 words or more, in anything that the agent did not write itself
    full = {" ".join(words(l)) for t in lines for l in t.splitlines() if len(words(l)) >= 5}
    n = sum(any(f" {l} " in " " + " ".join(words(s)) + " " for l in full) for p in logs for e in events(p) if e.get("type") != "assistant" for s in strings(e))
    print(f"  whole lines of 5 words or more: {len(full)}, places that hold one: {n}")
