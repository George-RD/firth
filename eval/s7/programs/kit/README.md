# The kit of the trial

These are the scripts and the templates of the prompts with which the trial of whole programs was run. Those here are byte for byte as they were used, so that everyone can check the pins of `../pre-registration.md`. They
are a record. Nothing in the repository's tests runs them, and they are not kept up with later changes. The runner, the audit and the analysis are not here: they are the files beside this directory, pinned at `fc06cc9`.

`sha256sum` gives:

| File | SHA-256 | Pinned beforehand |
| --- | --- | --- |
| `CASES.md` | `4e938d624761f2f64aaa126dd4db1113fb71d0b67fc5452a0cd8c4e45acce3df` | no pin |
| `check_cases.py` | `0dc9255f391a2bfebd8a0bd668c4d26f3a3818a53f7521e8a9c5d046159744ba` | no pin |
| `driver-prompt.template.md` | `51b8da7301c6cc22961149003ed2a1ad01fd06cb016c2eb837ff1a2d1390c79c` | yes, the same |
| `fill.py` | `756d69b9a79322e937db5dc4b6ff1623ecf9d0ffa0fc3b3f3b1cde3ed3b2b737` | no pin |
| `kit/drive.py` | `144d134402f904d9f1f64994b94eefe1131d9f634c774ed8a5a0cb371481ec69` | yes, the same |
| `kit/outcome.py` | `8b1e855d5f40ca307c3d5e4af560ddfda0376d9264bce7a359b54a59e8513509` | yes, the same |
| `make.py` | `280ee8021057f3d6160a04874d66a0b8f772c4a48e04ead2bb8b9517d61fba29` | no pin |
| `recount.py` | `b78a962723553698666f304d59fd8ceb2ff1c18062656d71287b348be23f0915` | yes, the same |
| `scoring-prompt.template.md` | `f0d72188d9c754f8cdbbe855c0b6b3e3c03f847cbf748bf917fea29ad12182cd` | yes, the same |
| `seal.py` | `479d3545cb3ceb7627bd26d4f3ad0dfac0f13d24876657adbd8524a28fc9341b` | no pin |
| `test_check_cases.py` | `67e105bfd4587989a40a2e260a7f571d3d8fd4f6b9d6ec981bd1dfc33d07fc97` | no pin |
| `test_make.py` | `13a3d72f732ade81a4f1c239a171be7413b2bef1890f10a6140a0a4a2e661a7e` | no pin |
| `test_recount.py` | `a41609c72e999cf444a923d940d7b849d839b5d6a981750e1c4c85503b77b556` | no pin |
| `test_seal.py` | `f822314776bd6545f4d26c5550e143256612b11e4daeb49994b8b3033a66c5e7` | no pin |

Files without a pin cannot be checked from outside against a digest that was published before the run. Two of them were in the first archive of the run, `kit-1`, whose commit is pinned: `seal.py`, and the driver's prompt
from step 3 on, filled, as `steps.md`. So whoever has the key can compare these.

## What is what

- `driver-prompt.template.md` and `scoring-prompt.template.md`: what the driver's session and the scoring session were told. `make.py` fills the names between two `@`. A filled prompt holds the key, so none is published.
- `kit/drive.py`: the mechanical steps of the driver. `kit/outcome.py`: what the rules ask for and the pinned scripts do not have.
- `seal.py`: makes, pushes and opens the encrypted archives. Its test is `test_seal.py`.
- `recount.py`: the count of rule 7, with a build of the repaired compiler. Its test is `test_recount.py`.
- `make.py` makes the kit, the plan and the prompts of a part, and `fill.py` prints the pins. Their test is `test_make.py`, which needs the settings of a part, and those came from a rehearsal.
- `check_cases.py` and `CASES.md`: how the roles wrote case files and checked them. The test is `test_check_cases.py`.

## What is left out

- The settings of the scored run, a file with paths of the machine that made it, those of the keys among them: 20 tasks, both languages, 3 samples to a cell, 4 authors at once, parts of 40, the seed 4228304017,
  the tools of `9c65acb`, the scripts of `fc06cc9`, the authors' commit `c67f2b9`. The plan and the prompts that came of them are in the archive `kit-1`.
- The scripts with which the prompts were rehearsed on made-up tasks, and their logs. Nothing here needs them to open, check or score the archives.
- The filled prompts, the key files (the keys are in `../keys.md`) and everything of the probe.
- `check_cases.py` names a path of the machine it was written on as the default of `--firth`, and expects a copy of `eval/s7` beside itself. Some scripts name `/home/user/firth` and `/root/r8` in the same way.
