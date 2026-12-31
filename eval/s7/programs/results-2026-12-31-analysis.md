Plan 1582fee4d200a9a211de65d8c847305c9eed75f73d4e2947ec84132f7a386c1c, known items d45ce839c66db5247e9ead5c78321b4522da4729522918ec031e941f2f51ac5f, manifest eacb2b69741d4c4a19e58fd3b60798fe0c5883078222b77b1e07e16a9cf7911e.
Tasks expected: 20.
Judged as a scored run.

# claude-sonnet-5-5

Not scored, since what the author wrote is withheld: r8-013. Every result stands here twice.
Every way to count them gives the same answer: yes.

## Counted as passed

| Language | Passed, first answer | Passed, within two rounds | Hidden cases passed, last answer |
| --- | --- | --- | --- |
| firth | 29 of 60 | 44 of 60 | 2234 of 2634 |
| python | 27 of 60 | 30 of 60 | 2628 of 2679 |

Within two rounds: Firth 0.733, Python 0.500, difference +0.233, p 0.0066, interval +0.050 to +0.433: Firth materially higher
First answer: Firth 0.483, Python 0.450, difference +0.033, p 0.8430, interval -0.167 to +0.233: no material difference shown
Answer: Yes, for programs of this kind.
Voids and crashes, and cells closed by three of them: firth 4, closed 0; python 0, closed 0. Tasks left out: 0.

Sensitivity, within two rounds, never the headline:
- without the tasks ruled out: Firth 0.733, Python 0.500, difference +0.233, p 0.0066, interval +0.050 to +0.433: Firth materially higher
- error text not compared: Firth 0.767, Python 0.800, difference -0.033, p 0.8141, interval -0.200 to +0.150: no material difference shown
- without the marked cases: Firth 0.733, Python 0.783, difference -0.050, p 0.6533, interval -0.250 to +0.150: no material difference shown

| Task | firth, first | firth, two rounds | python, first | python, two rounds |
| --- | --- | --- | --- | --- |
| apportion | 3 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| confmerge | 1 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| doccount | 0 of 3 | 0 of 3 | 0 of 3 | 0 of 3 |
| freight | 3 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| inkbook | 2 of 3 | 2 of 3 | 0 of 3 | 0 of 3 |
| kitlist | 0 of 3 | 2 of 3 | 2 of 3 | 3 of 3 |
| letterfill | 1 of 3 | 2 of 3 | 2 of 3 | 3 of 3 |
| loadvan | 3 of 3 | 3 of 3 | 1 of 3 | 1 of 3 |
| logburst | 3 of 3 | 3 of 3 | 3 of 3 | 3 of 3 |
| meterbill | 1 of 3 | 3 of 3 | 1 of 3 | 2 of 3 |
| outline | 1 of 3 | 2 of 3 | 1 of 3 | 1 of 3 |
| packlint | 0 of 3 | 2 of 3 | 3 of 3 | 3 of 3 |
| paycode | 0 of 3 | 0 of 3 | 0 of 3 | 0 of 3 |
| proofline | 1 of 3 | 2 of 3 | 3 of 3 | 3 of 3 |
| pulseplan | 1 of 3 | 2 of 3 | 1 of 3 | 1 of 3 |
| reconcile | 2 of 3 | 2 of 3 | 2 of 3 | 2 of 3 |
| roomday | 2 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| rulefilter | 3 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| seatplan | 1 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| subcheck | 1 of 3 | 1 of 3 | 2 of 3 | 2 of 3 |

| Session | firth, two rounds | python, two rounds |
| --- | --- | --- |
| scored-sonnet-1 | 15 of 19 | 10 of 20 |
| scored-sonnet-2 | 15 of 19 | 9 of 20 |
| scored-sonnet-3 | 14 of 22 | 11 of 20 |

The voids and crashes of the two languages differ by 2 or more.
firth:
- first answers that failed a visible case and have no second: 0
- programs run again after a tool failure or a kill: 0
- voids and crashes: audit 4
- versions of the harness: 2.1.358 60
- system prompts, by the start of their digest: 6bd5624b 60
- advisor on offer and not asked: none
- causes, failed cases of the last answer: refused 391, trap or traceback 11, wrong message or status 33, wrong output 7
- failed samples by worst case: loud 12, only the error text 2, silent 2; failed cases: loud 405, only the error text 30, silent 7
- minutes to the first answer, median and range: 11 (6 to 56)
- characters of the first program: 23898 (16502 to 53275)
- read the prompt to all its lines: 60 of 60 with a log
- shown the harness's sentence that names Python: 60 of 60 with a log
python:
- first answers that failed a visible case and have no second: 0
- programs run again after a tool failure or a kill: 0
- voids and crashes: none
- versions of the harness: 2.1.358 60
- system prompts, by the start of their digest: 6bd5624b 60
- advisor on offer and not asked: none
- causes, failed cases of the last answer: trap or traceback 1, wrong message or status 40, wrong output 10
- failed samples by worst case: loud 5, only the error text 17, silent 8; failed cases: loud 10, only the error text 30, silent 11
- minutes to the first answer, median and range: 1 (0 to 5)
- characters of the first program: 9189 (4991 to 27406)
- read the prompt to all its lines: 60 of 60 with a log
- shown the harness's sentence that names Python: 60 of 60 with a log

Output tokens: 10190048, from the logs of 124 of 124 samples

Refused answers: first 26, second 8
| Class | Diagnostics | Codes |
| --- | --- | --- |
| stack effects | 18 | firth.type.branch-mismatch 14, firth.type.declared-effect-mismatch 4 |
| checked types | 3 | firth.type.primitive-input-mismatch 2, firth.type.word-input-mismatch 1 |
| linear ownership | 0 | none |
| other refusal | 20 | firth.syntax.definition-ended-early 5, firth.syntax.invalid-item 15 |

Executors on the passing answers, by case: not compared 1, passed 1852, too large 68
Kernel cost of a case, median and range: 7011 (9 to 42049360)

## Counted as failed

| Language | Passed, first answer | Passed, within two rounds | Hidden cases passed, last answer |
| --- | --- | --- | --- |
| firth | 29 of 60 | 43 of 60 | 2234 of 2634 |
| python | 27 of 60 | 30 of 60 | 2628 of 2679 |

Within two rounds: Firth 0.717, Python 0.500, difference +0.217, p 0.0135, interval +0.017 to +0.433: Firth materially higher
First answer: Firth 0.483, Python 0.450, difference +0.033, p 0.8430, interval -0.167 to +0.233: no material difference shown
Answer: Yes, for programs of this kind.
Voids and crashes, and cells closed by three of them: firth 4, closed 0; python 0, closed 0. Tasks left out: 0.

Sensitivity, within two rounds, never the headline:
- without the tasks ruled out: Firth 0.717, Python 0.500, difference +0.217, p 0.0135, interval +0.017 to +0.433: Firth materially higher
- error text not compared: Firth 0.750, Python 0.800, difference -0.050, p 0.6431, interval -0.233 to +0.150: no material difference shown
- without the marked cases: Firth 0.717, Python 0.783, difference -0.067, p 0.5064, interval -0.267 to +0.150: no material difference shown

| Task | firth, first | firth, two rounds | python, first | python, two rounds |
| --- | --- | --- | --- | --- |
| apportion | 3 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| confmerge | 1 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| doccount | 0 of 3 | 0 of 3 | 0 of 3 | 0 of 3 |
| freight | 3 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| inkbook | 2 of 3 | 2 of 3 | 0 of 3 | 0 of 3 |
| kitlist | 0 of 3 | 2 of 3 | 2 of 3 | 3 of 3 |
| letterfill | 1 of 3 | 2 of 3 | 2 of 3 | 3 of 3 |
| loadvan | 3 of 3 | 3 of 3 | 1 of 3 | 1 of 3 |
| logburst | 3 of 3 | 3 of 3 | 3 of 3 | 3 of 3 |
| meterbill | 1 of 3 | 3 of 3 | 1 of 3 | 2 of 3 |
| outline | 1 of 3 | 2 of 3 | 1 of 3 | 1 of 3 |
| packlint | 0 of 3 | 1 of 3 | 3 of 3 | 3 of 3 |
| paycode | 0 of 3 | 0 of 3 | 0 of 3 | 0 of 3 |
| proofline | 1 of 3 | 2 of 3 | 3 of 3 | 3 of 3 |
| pulseplan | 1 of 3 | 2 of 3 | 1 of 3 | 1 of 3 |
| reconcile | 2 of 3 | 2 of 3 | 2 of 3 | 2 of 3 |
| roomday | 2 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| rulefilter | 3 of 3 | 3 of 3 | 2 of 3 | 2 of 3 |
| seatplan | 1 of 3 | 3 of 3 | 0 of 3 | 0 of 3 |
| subcheck | 1 of 3 | 1 of 3 | 2 of 3 | 2 of 3 |

| Session | firth, two rounds | python, two rounds |
| --- | --- | --- |
| scored-sonnet-1 | 14 of 19 | 10 of 20 |
| scored-sonnet-2 | 15 of 19 | 9 of 20 |
| scored-sonnet-3 | 14 of 22 | 11 of 20 |

The voids and crashes of the two languages differ by 2 or more.
firth:
- first answers that failed a visible case and have no second: 0
- programs run again after a tool failure or a kill: 0
- voids and crashes: audit 4
- versions of the harness: 2.1.358 60
- system prompts, by the start of their digest: 6bd5624b 60
- advisor on offer and not asked: none
- causes, failed cases of the last answer: refused 391, trap or traceback 11, wrong message or status 33, wrong output 7
- failed samples by worst case: loud 12, only the error text 2, silent 2; failed cases: loud 405, only the error text 30, silent 7
- minutes to the first answer, median and range: 11 (6 to 56)
- characters of the first program: 23898 (16502 to 53275)
- read the prompt to all its lines: 60 of 60 with a log
- shown the harness's sentence that names Python: 60 of 60 with a log
python:
- first answers that failed a visible case and have no second: 0
- programs run again after a tool failure or a kill: 0
- voids and crashes: none
- versions of the harness: 2.1.358 60
- system prompts, by the start of their digest: 6bd5624b 60
- advisor on offer and not asked: none
- causes, failed cases of the last answer: trap or traceback 1, wrong message or status 40, wrong output 10
- failed samples by worst case: loud 5, only the error text 17, silent 8; failed cases: loud 10, only the error text 30, silent 11
- minutes to the first answer, median and range: 1 (0 to 5)
- characters of the first program: 9189 (4991 to 27406)
- read the prompt to all its lines: 60 of 60 with a log
- shown the harness's sentence that names Python: 60 of 60 with a log

Output tokens: 10190048, from the logs of 124 of 124 samples

Refused answers: first 26, second 8
| Class | Diagnostics | Codes |
| --- | --- | --- |
| stack effects | 18 | firth.type.branch-mismatch 14, firth.type.declared-effect-mismatch 4 |
| checked types | 3 | firth.type.primitive-input-mismatch 2, firth.type.word-input-mismatch 1 |
| linear ownership | 0 | none |
| other refusal | 20 | firth.syntax.definition-ended-early 5, firth.syntax.invalid-item 15 |

Executors on the passing answers, by case: not compared 1, passed 1852, too large 68
Kernel cost of a case, median and range: 7011 (9 to 42049360)
