export const meta = {
  name: 'review-pr',
  description: 'Review a PR head: one reviewer per slice plus one cross-cutting reviewer in parallel, then one batched adversarial verifier of the actionable findings',
  whenToUse: 'Every PR head that needs approval (rule 14). Pass args: pr, head, base, title, context, buildWorktree, scratch, slices[{key, model, paths, focus}], cross{model, focus}',
  phases: [
    { title: 'Review', detail: 'cross-cutting reviewer and slice reviewers' },
    { title: 'Verify', detail: 'batched adversarial verification of must-fix and should-fix findings' },
  ],
}

const A = args
const SCR = A.scratch
const COMMON = `
You are an independent reviewer of PR #${A.pr} in George-RD/firth ("${A.title}"). Head under review: ${A.head}. Base: ${A.base} (main). AGENTS.md rules apply; you review against them and against the goal the PR claims to meet. Approve nothing beyond this exact head (rule 14).

Context from the coordinator:
${A.context}

How this review works (follow it; it is built to be fast):
- CI is authoritative for the full suite (lake build, lake test, cargo test, pins, programs, tools tests) and must be green before merge anyway. Do NOT re-run the whole suite. Spend your time on what CI cannot check: reading the code against its spec and the PR's claims, adversarial inputs run through the real binaries, and planted mutants (rule 9: does a test fail when the behaviour it guards is broken?). Run a targeted test or build only when you need it to settle a question.
- A warm, built checkout of the head is at ${A.buildWorktree}. Treat it as READ-ONLY: run its binaries (e.g. .lake/build/bin/*, src/runtime/vm/target/*) and read its files, but never edit it.
- To plant mutants, make your own worktree: \`git -C /home/user/firth worktree add --detach <dir> ${A.head}\`, then \`cp -a ${A.buildWorktree}/.lake <dir>/\` (and src/runtime/vm/target if you need the VM build) so only the modules you touch rebuild. Use <dir> = ${SCR}/wt-<your label>. Restore nothing there; remove it when done with \`git -C /home/user/firth worktree remove --force <dir>\`, and report that you did.
- Read-only towards GitHub and the branch: no commits, pushes, comments or thread resolution.
- Machine: 15 GB RAM, 4 cores, shared with other agents. Run lake/lean WITHOUT ulimit -v (Lean aborts with "failed to create thread" under any limit here). At most one build at a time; if a build dies (exit 134, out of memory), wait a few minutes and retry once. A check that failed to start is not a pass. Use \`ulimit -v 4000000\` only for cargo test.
- Never read subagent transcript .jsonl files. Your scratch directory: ${SCR}/<your label>.
- Every claim names its evidence (command and output, or file:line read). Keep "ran" and "read" apart. List what you did not check.
- Flag only what affects correctness, the requirements or a rule. Severity: must-fix (a bug, or a rule broken), should-fix (a real gap that must not merge unfixed or unfiled, rule 15), note (no action needed for merge). Do not pad: an empty findings list is a valid result.
`

const FINDINGS = {
  type: 'object',
  properties: {
    verdict: { type: 'string', enum: ['APPROVE', 'CHANGES_REQUESTED'] },
    summary: { type: 'string' },
    ran: { type: 'array', items: { type: 'string' } },
    not_checked: { type: 'array', items: { type: 'string' } },
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          severity: { type: 'string', enum: ['must-fix', 'should-fix', 'note'] },
          title: { type: 'string' },
          where: { type: 'string' },
          evidence: { type: 'string' },
          suggested_fix: { type: 'string' },
        },
        required: ['id', 'severity', 'title', 'where', 'evidence', 'suggested_fix'],
      },
    },
  },
  required: ['verdict', 'summary', 'ran', 'not_checked', 'findings'],
}

const VERDICTS = {
  type: 'object',
  properties: {
    verdicts: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          verdict: { type: 'string', enum: ['confirmed', 'refuted', 'partly'] },
          evidence: { type: 'string' },
          severity_after_check: { type: 'string', enum: ['must-fix', 'should-fix', 'note', 'none'] },
        },
        required: ['id', 'verdict', 'evidence', 'severity_after_check'],
      },
    },
    additional: { type: 'string' },
  },
  required: ['verdicts', 'additional'],
}

const sliceList = (A.slices || []).map(s => `- ${s.key}: ${s.paths.join(', ')}`).join('\n')

const items = []
if (A.cross) items.push({
  key: 'cross',
  model: A.cross.model || 'opus',
  prompt: `Your role: the CROSS-CUTTING reviewer. Other reviewers each own one slice of the diff:
${sliceList}
You own everything that falls between them: behaviour that spans files (a contract defined in one file and relied on in another; the same rule stated in code, help text, docs, tests and todos; protocol between Lean and the VM; CI wiring), files no slice names, the merge state against current main (\`git fetch origin main\`, then \`git merge-tree --write-tree origin/main ${A.head}\` and whether the head's merge-base is behind main in a way that matters), and whether the PR as a whole does what its body and todo claim (rule 1 to 3, rule 6 gaps filed, rule 13 one coherent change, rule 15 defects fixed or filed). Read the full diff (\`git diff ${A.base}...${A.head}\` in the build worktree) first, at the level of how the pieces fit, then dig where they meet.
${A.cross.focus || ''}`,
})
for (const s of A.slices || []) items.push({
  key: s.key,
  model: s.model || 'sonnet',
  prompt: `Your role: the reviewer for ONE slice of the diff, "${s.key}": ${s.paths.join(', ')}. Read that slice's diff (\`git diff ${A.base}...${A.head} -- <paths>\`) and the code around it in full; read other files only as far as you need to judge this slice. Another reviewer covers cross-file behaviour, so go deep here rather than wide.
${s.focus || ''}`,
})

log(`Reviewing PR #${A.pr} at ${A.head.slice(0, 7)}: ${items.length} reviewers (${items.map(i => i.key).join(', ')})`)

const reviews = await parallel(items.map(it => () =>
  agent(COMMON + '\n' + it.prompt + `\nYour label: ${it.key}.`, { label: `review:${it.key}`, phase: 'Review', model: it.model, schema: FINDINGS })
    .then(r => r && { key: it.key, ...r })))

const got = reviews.filter(Boolean)
const missing = items.filter(it => !got.find(r => r.key === it.key)).map(it => it.key)
if (missing.length) log(`No result from: ${missing.join(', ')}`)

// Barrier is needed: dedupe across slices before verifying.
const seen = new Set()
const actionable = []
for (const r of got) for (const f of r.findings) {
  if (f.severity === 'note') continue
  const k = (f.where.split(/[\s,(]/)[0] + '|' + f.title.toLowerCase().slice(0, 50))
  if (seen.has(k)) continue
  seen.add(k)
  actionable.push({ ...f, id: `${r.key}:${f.id}` })
}

let verifications = []
if (actionable.length) {
  const per = 6
  const batches = []
  for (let i = 0; i < actionable.length; i += per) batches.push(actionable.slice(i, i + per))
  log(`${actionable.length} actionable findings, ${batches.length} verifier(s)`)
  verifications = await parallel(batches.map((b, i) => () =>
    agent(COMMON + `
Your role: ADVERSARIAL VERIFIER. Your label: verify${i}. Try to REFUTE each finding below by reproducing it yourself (run the command, plant the mutant in your own worktree, read the code). Confirm only what you reproduce; mark partly where only part holds; refute what does not hold. Give a severity after your check. In "additional", name anything the reviewers missed that you noticed while checking (or "none").
Findings:
${JSON.stringify(b, null, 1)}`,
      { label: `verify${i}`, phase: 'Verify', model: 'sonnet', schema: VERDICTS })))
}

const verdicts = verifications.filter(Boolean).flatMap(v => v.verdicts)
const confirmed = actionable.filter(f => {
  const v = verdicts.find(x => x.id === f.id)
  return !v || (v.verdict !== 'refuted' && v.severity_after_check !== 'none' && v.severity_after_check !== 'note')
}).map(f => ({ ...f, verification: verdicts.find(x => x.id === f.id) || 'unverified' }))

return {
  pr: A.pr,
  head: A.head,
  approve: got.length === items.length && confirmed.length === 0,
  missing_reviewers: missing,
  confirmed,
  notes: got.flatMap(r => r.findings.filter(f => f.severity === 'note').map(f => ({ ...f, id: `${r.key}:${f.id}` }))),
  reviews: got.map(r => ({ key: r.key, verdict: r.verdict, summary: r.summary, ran: r.ran, not_checked: r.not_checked })),
  verifier_additional: verifications.filter(Boolean).map(v => v.additional),
}
