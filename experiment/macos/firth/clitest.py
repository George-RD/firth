"""Makes firthCliTest say what it is about to do, before each check that it does,
and go on when one of its parts stops with an error."""
import re
from pathlib import Path

path = Path("src/agent/FirthCliTest.lean")
text = path.read_text()
# What the test itself needs of Linux, by other means, so that what it checks is
# reached: the state, children, output file and memory of a process.
for old, new in (
        ("s=$(cut -d' ' -f3 /proc/$p/stat 2>/dev/null)", "s=$(ps -o stat= -p $p 2>/dev/null | cut -c1)"),
        ("$(cat /proc/$PPID/task/$PPID/children)", "$(pgrep -P $PPID)"),
        ("readlink /proc/$$/fd/1", "lsof -a -p $$ -d 1 -Fn | sed -n s/^n//p"),
        ("sed -i 's/", "perl -pi -e 's/"),
        ("""  let out ← IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c", script, "sh",
    (root / ".lake" / "build" / "bin" / "firth").toString, scratch.toString, ← findVm none] }
  pure {""", """  let vm ← findVm none
  let out ← try IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c", script, "sh",
      (root / ".lake" / "build" / "bin" / "firth").toString, scratch.toString, vm] }
    catch error => pure { exitCode := 999, stdout := "", stderr := toString error }
  pure {"""),
        ('"--default-signal=TERM,INT,HUP", ', ""),
        ("""  let .ok status ← (IO.FS.readFile s!"/proc/{pid}/status").toBaseIO | return none
  return (status.splitOn "\\n").findSome? fun line =>
    if line.startsWith "VmHWM:" then ((line.splitOn " ").filter (!·.isEmpty))[1]?.bind (·.toNat?)
    else none
""", """  let ran ← IO.Process.output { cmd := "ps", args := #["-o", "rss=", "-p", toString pid] }
  return ran.stdout.trimAscii.toString.toNat?
""")):
    assert old in text, old
    text = text.replace(old, new)
head, main = text.split("\ndef main (args", 1)
main, parts = re.subn(r"^  (\w+) counter$",
                      r'''  IO.println s!"=== \1 at {← IO.monoMsNow}"
  try \1 counter catch error => expectThat counter "\1 stopped" false (toString error)''',
                      main, flags=re.M)
assert parts > 20
out, marked, on = [], 0, False
for number, line in enumerate(head.split("\n"), 1):
    if line.startswith("private def longRuns"):
        on = True
    if re.match(r"private def \w+ \(counter", line):
        on = True
    elif line.startswith(("private def", "def ")):
        on = False
    found = on and re.match(r"( +)(let (mut )?[\w⟨⟩, ]+ ← .*|expect(?!That)\w* .*|for .* in .* do)$", line)
    if found:
        shown = line.strip()[:110].replace("\\", "\\\\").replace('"', '\\"')
        out.append(f'{found[1]}starting {number} "{shown}"')
        marked += 1
    out.append(line)
assert marked > 200, marked
new = "\n".join(out).replace("private def expectThat (counter", '''set_option maxRecDepth 8192

private def starting (line : Nat) (text : String) : IO Unit := do
  IO.println s!"start {line}: {text}"
  (← IO.getStdout).flush

private def expectThat (counter''', 1)
path.write_text(new + "\ndef main (args" + main)
print(marked, "places marked")
