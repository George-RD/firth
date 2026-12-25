"""The script of `firth run` without `command exec`: bash 3.2, the shell of macOS,
keeps copies of the descriptors that it replaces, and then never ends at `exit`."""
from pathlib import Path

path = Path("src/agent/Firth/Cli/Pipeline.lean")
text = path.read_text()
for old, new in (
        (r'''  "  mkfifo -- \"$1/closed\" && command exec 4<>\"$1/closed\" 1>\"$1/closed\" 4>&- || exit 125\nfi\n" ++''',
         r'''  "  mkfifo -- \"$1/closed\" && (: 4<>\"$1/closed\") || exit 125\n  exec 4<>\"$1/closed\" 1>\"$1/closed\" 4>&-\nfi\n" ++'''),
        (r'''then command exec 3<\"$1/image\" || exit 125; else''', r'''then (: 3<\"$1/image\") || exit 125; exec 3<\"$1/image\"; else'''),
        (r'''  "command exec 6<\"$1/args\" 4<>\"$1/alive\" 5<\"$1/alive\" 4>&- || exit 125\n" ++''',
         r'''  "(: 6<\"$1/args\" 4<>\"$1/alive\") || exit 125\nexec 6<\"$1/args\" 4<>\"$1/alive\" 5<\"$1/alive\" 4>&-\n" ++''')):
    assert text.count(old) == 1, old
    text = text.replace(old, new)
path.write_text(text)
