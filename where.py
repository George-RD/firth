"""Where do the phrases that wait for a ruling stand? Prints kinds of places and counts, and no text."""
import collections, json, os, sys
S = os.environ.get("LOOP_SCRIPTS", "/root/loop-scripts/eval/s7")
sys.path[:0] = [S + "/loop", S + "/programs", S]
import loop, extract
held = loop.load(loop.HOME / "to-rule.json")
rows = held["rows"]
print(held["sample"], len(rows), "phrases;", dict(collections.Counter((k, len(extract.words(v)) == 6) for k, v, _ in rows)))
want = {tuple(extract.words(v)) for _, v, _ in rows}
log = loop.raw(loop.load(loop.HOME / "ids.json")[held["sample"]])
def leaves(x, at):
    if isinstance(x, dict):
        for k, v in x.items():
            yield from leaves(v, at + "." + str(extract.word(k)))
    elif isinstance(x, list):
        if x and all(isinstance(v, (str, int, float)) for v in x):
            yield at + "[]", x
        else:
            for v in x:
                yield from leaves(v, at + "[]")
    else:
        yield at, x
names, files, seen, found = {}, {}, collections.defaultdict(lambda: [0, 0, set()]), set()
for n, line in enumerate(log.read_text().split("\n"), 1):
    if not line.strip():
        continue
    ev = json.loads(line)
    msg = ev.get("message") if isinstance(ev.get("message"), dict) else {}
    of = ""
    for b in msg.get("content") if isinstance(msg.get("content"), list) else []:
        if isinstance(b, dict) and b.get("type") == "tool_use":
            f = str((b.get("input") or {}).get("file_path", "")).rsplit("/", 1)[-1]
            names[b["id"]] = f"{extract.tool(b.get('name'))} {f if f in ('prompt.md', 'program.firth', 'inputs.json', 'result.txt') else ''}"
            of = names[b["id"]]
        if isinstance(b, dict) and b.get("type") == "tool_result":
            of = "result of " + names.get(b.get("tool_use_id"), "?")
    a = ev.get("attachment") if isinstance(ev.get("attachment"), dict) else {}
    for at, x in leaves(ev, ""):
        if hit := extract.runs(x) & want:
            s = seen[f"{extract.word(ev.get('type'))} {extract.word(a.get('type')) or ''} {of} {at}"]
            s[0] += 1; s[1] += len(hit); s[2].add(n); found |= hit
for k, (c, h, ns) in sorted(seen.items()):
    print(f"{k}: {c} places, {h} hits, log lines {sorted(ns)[:12]}")
print("phrases found in one text:", len(found), "of", len(want))
print("kinds of attachments:", dict(collections.Counter(str(extract.word((json.loads(l).get("attachment") or {}).get("type"))) for l in log.read_text().split("\n") if l.strip() and isinstance(json.loads(l).get("attachment"), dict))))
