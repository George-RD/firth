Plan 0d36ba3d628a1e624283177d7832d4d0fd5015d97a966ac90829fc5b3533b8fc, known items d45ce839c66db5247e9ead5c78321b4522da4729522918ec031e941f2f51ac5f, manifest 1dc5a1abcc3f6fd0d4ca180ca5a254916a8714bb44df495496d8f30a521e4d1f.
Tasks expected: 8.
Judged as a pool: no cell closes and the languages are not compared.

# claude-sonnet-5-5

| Language | Passed, first answer | Passed, within two rounds | Hidden cases passed, last answer |
| --- | --- | --- | --- |
| firth | 8 of 24 | 15 of 24 | 593 of 885 |

| Task | firth, first | firth, two rounds |
| --- | --- | --- |
| chatstats | 2 of 3 | 3 of 3 |
| classdoc | 1 of 3 | 1 of 3 |
| dialogtree | 1 of 3 | 2 of 3 |
| fuelcard | 1 of 3 | 2 of 3 |
| plotscript | 0 of 3 | 3 of 3 |
| pricerule | 2 of 3 | 3 of 3 |
| shiftfill | 1 of 3 | 1 of 3 |
| surveytab | 0 of 3 | 0 of 3 |

| Session | firth, two rounds |
| --- | --- |
| pool-1-firth | 15 of 24 |

firth:
- first answers that failed a visible case and have no second: 0
- programs run again after a tool failure or a kill: 0
- voids and crashes: audit 1
- versions of the harness: 2.1.358 24
- system prompts, by the start of their digest: 6bd5624b 24
- advisor on offer and not asked: none
- causes, failed cases of the last answer: refused 282, trap or traceback 44
- failed samples by worst case: loud 9; failed cases: loud 326
- minutes to the first answer, median and range: 25 (6 to 42)
- characters of the first program: 35323 (18147 to 43121)
- read the prompt to all its lines: 24 of 24 with a log
- shown the harness's sentence that names Python: 24 of 24 with a log

Output tokens: 6197392, from the logs of 25 of 25 samples

Refused answers: first 14, second 7
| Class | Diagnostics | Codes |
| --- | --- | --- |
| stack effects | 4 | firth.type.branch-mismatch 3, firth.type.declared-effect-mismatch 1 |
| checked types | 0 | none |
| linear ownership | 0 | none |
| other refusal | 19 | firth.name.unresolved 1, firth.syntax.definition-ended-early 7, firth.syntax.invalid-item 8, firth.syntax.invalid-name 3 |

Executors on the passing answers, by case: not compared 7, passed 509, too large 34
Kernel cost of a case, median and range: 12343 (9 to 249333422)
