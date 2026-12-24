"""Lets firthCliTest go on when one of its parts stops with an error."""
import re
from pathlib import Path

path = Path("src/agent/FirthCliTest.lean")
text = path.read_text()
head, main = text.split("\ndef main (args", 1)
main, changed = re.subn(r"^  (\w+) counter$",
                        r'''  IO.println "=== \1 at {← IO.monoMsNow}"
  try \1 counter catch error => expectThat counter "\1 stopped" false (toString error)''',
                        main, flags=re.M)
assert changed > 20
path.write_text(head + "\ndef main (args" + main.replace('IO.println "===', 'IO.println s!"==='))
