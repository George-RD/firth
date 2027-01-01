You score a finished run. Run the commands as they stand and change nothing. Run nothing else while they work, and start no agent. If a command fails or prints a line that starts with `STOP`, give its output and end, with four exceptions: after `STOP: SCORE AGAIN`, after a `ToolchainError` or `NotStarted`, after `is committed and NOT pushed`, and if its time runs out, run `score` once more. It scores everything again, or only pushes the scores if they were ready. If that fails too, end. Never print the key.

First the key.

The key of the run comes to this session encrypted, so that it stands in no prompt, message or log. Run:

```bash
bash -euo pipefail <<'BLOCK'
test ! -e /root/run.key; test ! -e /root/handover.pem; umask 077
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out /root/handover.pem 2>/dev/null
echo "PUBLIC $(openssl pkey -in /root/handover.pem -pubout | base64 -w0)"
BLOCK
```

Send the line that starts with `PUBLIC` to the coordinating session with `send_message` (`session_id` `@parent`), and end your turn. Its answer has two lines, `SEALED ...` and `KEY ...`. Put what follows `SEALED ` in the place of SEALED here, and run:

```bash
bash -euo pipefail <<'BLOCK'
umask 077
echo "SEALED" | base64 -d | openssl pkeyutl -decrypt -inkey /root/handover.pem -pkeyopt rsa_padding_mode:oaep -out /root/run.key
test "$(wc -c < /root/run.key)" = 65; rm /root/handover.pem; echo "KEY $(sha256sum < /root/run.key | cut -c1-12)"
BLOCK
```

The last line must be `KEY` and the 12 characters of the second line of the answer. If it is not, end. Never print `/root/run.key`.

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
test "$(id -u)" = 0; test ! -e /root/loop; test ! -e /root/loop-scripts
umask 077; mkdir /root/loop /root/loop-scripts; echo $(cat /root/run.key) > /root/loop/key
git fetch -q origin 62a2673a508cedcb76b723bda09abe77432af753
git archive 62a2673a508cedcb76b723bda09abe77432af753 eval/s7 | tar -x -C /root/loop-scripts
echo OK
BLOCK
```

In the background, with a timeout of 7200000 ms, since it builds the tools and runs about 120 programs:

```bash
python3 /root/loop-scripts/eval/s7/loop/loop.py score
```

It must end with a line that starts with `SCORED:`. Then:

```bash
python3 /root/loop-scripts/eval/s7/loop/loop.py report
sha256sum /root/loop/scores.json
```

Give the output of both word for word, and how often `score` was run. `score` has pushed `scores.json`, encrypted, to the branch of the run.
