You score a finished run. Run the commands as they stand and change nothing. Run nothing else while they work, and start no agent. If a command fails or prints a line that starts with `STOP`, give its output and end, with two exceptions: after `STOP: SCORE AGAIN`, and after a `ToolchainError` or `NotStarted`, run `score` once more. It scores everything again. If that fails too, end. Never print the key.

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
test "$(id -u)" = 0; test ! -e /root/loop; test ! -e /root/loop-scripts
umask 077; mkdir /root/loop /root/loop-scripts; echo @KEY@ > /root/loop/key
git fetch -q origin @SCRIPTS@
git archive @SCRIPTS@ eval/s7 | tar -x -C /root/loop-scripts
echo OK
BLOCK
```

In the background, with a timeout of 7200000 ms, since it builds the tools and runs about 120 programs:

```bash
@LOOP@ score
```

It must end with a line that starts with `SCORED:`. Then:

```bash
@LOOP@ report
sha256sum /root/loop/scores.json
```

Give the output of both word for word, and how often `score` was run. Copy `/root/loop/scores.json` to the place that you are told.
