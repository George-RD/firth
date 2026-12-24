#!/bin/bash
# Runs firthCliTest on a terminal, so that each line comes out at once, and says
# what was running when 9 minutes had passed.
script -q /dev/null .lake/build/bin/firthCliTest > cli.txt 2>&1 < /dev/null &
test=$!
for i in $(seq 54); do kill -0 $test 2>/dev/null || break; sleep 10; done
if kill -0 $test 2>/dev/null; then
  echo "STILL RUNNING after 9 minutes; the last lines and the processes:"
  tail -5 cli.txt | cut -c1-600
  ps -axo pid,ppid,pgid,etime,command | grep -E "firth|sleep|/bin/sh -c|yes" | grep -v grep | cut -c1-400
  pkill -KILL -f firthCliTest
fi
tr -d '\r' < cli.txt | grep -v '^ok' | cut -c1-900 | head -500
echo "passed: $(grep -c '^ok' cli.txt), failed: $(grep -c '^FAIL' cli.txt)"
