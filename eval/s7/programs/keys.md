# The keys of the trial's archives

The archives of the trial lie on branches of this repository, encrypted, one archive to a commit. The message of each commit has the SHA-256 of the plain archive. This file says which key opens which branch. The report is
`results-2026-12-31.md`.

**When a key may stand here.** The pre-registration and `dec.r8-kept-logs` (point 3) let a key out only after a fresh agent has read every kept free text once for private content. That was done on 31 December 2026, before this file was pushed, by ten agents and then by two reviewers of this file.

- *What was read.* All archives of the branches below were opened, each by itself, so that no earlier version of a file was missed: 7,161 files, 3,548 of them different. Ten fresh agents read the texts, one of them the words. The other nine read every line of the prose, the
  rulings and the reports, the comments of the programs and their strings on one line, and every line of an author's text or program that has a comment, a string or a sentence.
- *What that left out, and who read it.* The script that cut the texts for the ten had dropped the inner lines of texts over several lines (1,183 lines in 67 files), the comments and strings of 22 scripts for random inputs (494), and 3,913
  words of other program code. The independent reviewer of this file, a fresh agent, found this and read them on the same day, before the push.
  The names of the cases and the reasons of the planted ones, which are prose in the files of test data, had also gone into the list of words only. A second reviewer, a fresh agent, read them on 31 December 2026 (2,155 names, 488 reasons), before the push.
- *What was not read line by line.* Lines that already stand in this repository, and repeated lines. Generated test data, results and the remaining lines of code were reduced to a list of their distinct words, and that list was filtered by script and the rest read.
  The list first lacked the code of the program files: the 3,913 words above.
- *What was searched by script in every file:* addresses, ids of sessions and accounts, tokens, keys, private paths and web sites. The first reviewer ran a search of its own over every file, raw and decoded,
  and went through every field of nine kinds of record in JSON (the extracts, the lists of calls, the times and the like).
- *Result.* Nothing private was found. What was named as harmless: paths of throwaway containers, field names of the harness without their values, and notes that raw logs hold ids and private notes, without any of those. No reading can rule out what it did not notice.

| Key | What it is of | Value |
| --- | --- | --- |
| 1 | pool 1 in Python | `ae8be4c5e53d33c1db6fcf4027046528e90bcec06498444627f0e65cb5518250` |
| 2 | pool 1 in Firth | `b4ff4aecdc0c179bf26fb38d5220c8cb02bc473e43b52c9a70afd9e005c5cb98` |
| 3 | the scored set, its cases | `00fadae14700afa5c8cc754d0214188e2f0b12367fedb09e23cfe4cf9a56a732` |
| 4 | the scored set, its references, bounds, mutants and random inputs | `f530176e0b58d6218f537020724e359674dfd9b2885429c3760a97edf941b292` |
| 5 | the scored run | `b2d33a98fdd2db98588dfe13b7aa5c553357338a0ad9fa182062f5a793125b1c` |

| Branch | What it holds | Archives | Last commit | Key |
| --- | --- | --- | --- | --- |
| `claude/r8-sets` | the tasks of pool 1 with their hidden cases and Python references | `set-1` | `67e4eab` | 1 |
| `claude/r8-run-pool-1-python` | the kit, the authors' files, the scores | 74, `kit-1` to `end-2` | `ad38ee8` | 1 |
| `claude/r8-set-pool-1-firth` | the tasks of pool 1 for the scoring session in Firth | `set-1` | `5c4b150` | 2 |
| `claude/r8-run-pool-1-firth` | the kit, the authors' files, the scores | 68, `kit-1` to `end-3` | `a8ac2fa` | 2 |
| `claude/r8-set-scored` | the hidden cases as first written, and as used | `set-1`, `set-2` | `95c0409` | 3 |
| `claude/r8-set-scored` | references, bounds, mutants, random inputs | `set-3` | `2009183` | 4 |
| `claude/r8-run-scored-sonnet` | the kit, the authors' files, the statuses, the scores, the executors | 276, `kit-1` to `end-3` | `19147ec` | 5 |
| `claude/r8-set-scored-sonnet` | the scored tasks as the scoring session got them | `set-1` | `9b16a96` | 5 |
| `claude/r8-run-probe` | a probe of the harness | 6 | `1cc845b` | not published |

The key of the probe of 23 December is not published. The probe used a task of its own and is no part of the trial (`pre-registration.md`, "What is pinned, and what cannot be read yet").

## How to open them

`kit/seal.py` opens a branch and compares each archive with the SHA-256 in its commit. `KEYFILE` holds one key and a newline.

```sh
git fetch origin claude/r8-run-scored-sonnet
python3 -B eval/s7/programs/kit/seal.py open --key KEYFILE --repo . --ref FETCH_HEAD open
```

`claude/r8-set-scored` needs two keys, so open its first two archives by `--ref 95c0409` with key 3, and the third by hand with key 4:

```sh
git show 2009183:set-3.enc > set-3.enc
openssl enc -d -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -pass file:KEYFILE -in set-3.enc | tar -xz -C DIRECTORY
```

## What the archives do not hold

- What the author of `r8-013` wrote is withheld. The archives have the digests of the files and the reason.
- Raw logs are not published. They hold ids of the account and private notes. The archives have an extract of each, with every call and message, the tokens, and the output of each check.
- 52 files of the archives of the scored set hold paths of a temporary directory of the container in which the set was made. They are harmless and were left as they are.
