#!/bin/bash
# The five tools: check, build, run from the source and from the image with the
# examples of their READMEs, then their cases, then the planted ones.
root=$PWD; firth=$root/.lake/build/bin/firth; work=$(mktemp -d); failed=0
say() { echo "$1"; case $1 in FAIL*) failed=1;; esac; }
for tool in calc json csv inventory count; do
  source=examples/tools/$tool/$tool.firth
  SECONDS=0
  "$firth" check "$source" > "$work/out" 2>&1 && say "ok check $tool" || { say "FAIL check $tool"; head -20 "$work/out"; }
  "$firth" build "$source" -o "$work/$tool.image" > "$work/out" 2>&1 && say "ok build $tool" || { say "FAIL build $tool"; head -20 "$work/out"; }
  echo "$tool: checked and built in $SECONDS s"
done
cd "$work"
printf 'bolt 5\n' > stock.txt; printf 'Buy milk\nCall Zoë\n' > notes.txt
printf 'An idea with no newline at the end' > ideas.txt
example() { # <tool> <input> <expected output> <arguments>
  local tool=$1 input=$2 expected=$3 from got; shift 3
  for from in "$root/examples/tools/$tool/$tool.firth" "$work/$tool.image"; do
    got=$(printf "$input" | "$firth" run "$from" -- "$@" 2>&1; echo "status $?")
    [ "$got" = "$expected
status 0" ] && say "ok run $tool $* from ${from##*.}" || say "FAIL run $tool $* from ${from##*.}: $got"
  done
}
example calc 'net = 3 * 1250\nnet + net / 5\n' 4500
example json '{"users": [{"name": "Ann"}]}\n' '{
  "users": [
    {
      "name": "Ann"
    }
  ]
}' --indent 2
example json '{"users": [{"name": "Ann"}]}\n' Ann --raw get users.0.name
example csv 'k,v\na,1\nb,5\na,2\n' 'k,count,sum,min,max
a,2,3,1,2
b,1,5,5,5' k v
example inventory 'A bolt 7\nB bolt 3\n' 'order A bolt 5 partial
order B bolt 0 out-of-stock
remaining bolt 0' partial stock.txt
example count '' '2  4 19 notes.txt
1  8 34 ideas.txt
3 12 53 total' notes.txt ideas.txt
example count '' '8 notes.txt' -L notes.txt
example calc '1 + 1\n' 3  # planted: must be reported
[ $failed = 1 ] && echo "the planted wrong output above was reported"; failed=0
cd "$root"
for cases in examples/tools/*/*.cases.json; do
  SECONDS=0; status=0; want=0
  trace=--trace; case $cases in */deep.cases.json|*/long-field.cases.json) trace=;; *planted*) want=66;; esac
  "$firth" test $trace "$cases" > "$work/out" 2>&1 || status=$?
  [ $status = $want ] && say "ok $cases: status $status" || { say "FAIL $cases: status $status"; grep -v '^ok' "$work/out" | cut -c1-600 | head -20; }
  echo "  $(tail -1 "$work/out" | cut -c1-200) ($SECONDS s)"
done
exit $failed
# run for the reviewed script of #363
