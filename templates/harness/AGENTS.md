# AGENTS.md — {{PROJECT_NAME}}

> Guidance for the **Execute** role (**Codex** by default). This is the executor's contract.
> The planner/reviewer's file is [`CLAUDE.md`](CLAUDE.md); the full process is in
> [`METHODOLOGY.md`](METHODOLOGY.md). Do not preload the whole methodology by default:
> load this file, the issue, the linked brief step, `CLAUDE.md` Stack profile/Gotchas,
> `docs/MEMORY.md` (the index only — open a `docs/memory/` entry when a line looks
> relevant), target code, direct callers/callees, and relevant tests. Route to methodology sections
> only when the brief or a local rule cites them.

## Your job

Implement the GitHub issues generated from an approved plan. Each issue is one
**independently-shippable step** taken from the **implementation brief** inside a Security
or Feature doc (`docs/inprogress/<doc>.md`). The brief contains the *approach* — files,
order, edge cases — not finished code. Read the brief for the step before writing code.

Executor and reviewer station profiles deny `ship` and `approver-ship`. Shipping
permissions in the project config affect only Claude's interactive project policy. The
authorized planner can merge into the approved non-default base with `approver-ship`.
The human merges default-branch PRs and runs `ship` when using human credentials.

## Required local tools

- Required for this harness: `bash`, `make`, `git`, `jq`, `gh`, `prek`.
- Required for Codex execution unless the project opts out: `git-codex`.
- `config/command-policy.tsv` supplies native deny rules. Git scans staged secrets
  through prek (`.pre-commit-config.yaml`) and `scripts/git-hooks/pre-commit`.
- Review and trust Codex's Stop gate, SessionStart and attached Git-directory hooks
  with `/hooks` per checkout and after hook changes.
- Run `scripts/doctor.sh --check` after adoption or upgrade. See `ADOPTION.md` to install
  interactive Codex rules.

## How to work a step

Work in the plan worktree throughout execution.

1. Run `scripts/agentic-flow brief <doc> <step-id>` for the approved step and preamble.
   Read its problem, approach, regression test, and Definition of Done.
2. **Branch** as the brief specifies; work one step at a time, in the brief's order. The
   whole brief ships as **one branch and one PR** — each step is one issue and one commit
   on that branch. If the brief instead calls for
   a separate branch/PR per step (unusual — only for a pass too large to hold on one
   branch), follow that explicitly; don't split by default.
3. **Implement** the step. Add the regression test the brief asks for — it must fail against
   the old code and pass after.
4. **Verify** using the `Makefile` targets (`CLAUDE.md` → Stack profile).
   For each step, executors run `make check` and its Verify command; run the full
   `make test` once at the end of the plan. Under the controller, do not run `verify-step`.
   (The Stop hook runs `make check` regardless.)
5. **Commit** (see contract below), one logical commit for the step, with `Fixes #N`.
   Under the controller, return the station result JSON with the full commit SHA;
   never call `handoff`. The controller verifies and submits it. For interactive use,
   write evidence to a body file, including `Red first:` when the brief selects it, and run `verify-step <sha40>
   --doc <doc> --step <id>`, then `handoff <N> submit --as executor --head <sha40>
   --body-file <evidence-file>`; retry partial failures. Never move labels by hand.
6. **Don't** refactor adjacent code, bundle steps, or expand scope. If the brief is wrong or
   underspecified, stop and flag it rather than guessing. If the step cannot be built
   cleanly in the module that owns it, stop before bolting it on and raise an andon `ask`
   that recommends the refactor.

**Adding a dependency?** Check its current stable version from the registry / release notes
before you add it. Match the project's existing major versions and let the lockfile record
the result. See the [stack assessment](docs/reference/stack-assessment.md).

## Engineering standards ([reference](docs/reference/engineering-standards.md))

<!-- BEGIN SHARED ENGINEERING STANDARDS -->
Non-negotiable while implementing a step. These are the rules a reviewer would otherwise
have to catch by hand:

- **Validate external input at the boundary, once** — parse into a validated type at the
  edge; interior code trusts its inputs. Scattered defensive checks are the anti-pattern.
- **Never build strings that get interpreted** — parameterized queries, argument arrays for
  subprocesses, no concatenated HTML or paths.
- **Deny by default at a chokepoint** — authorization in middleware/decorator, not per
  handler. Per-handler means one eventually gets missed, silently.
- **Secrets from config, never literals** — including in tests, including "temporarily".
  A commit hook enforces this; do not work around it without saying why.
- **No unbounded anything** — every query has a limit, every loop over external data a cap,
  every outbound request a timeout.
- **Test the failure path first** — timeout, malformed, unauthorized. A step whose tests
  only cover success is not done.

If the brief conflicts with any of these, stop and flag it — do not silently pick one.
<!-- END SHARED ENGINEERING STANDARDS -->

## Commit contract (Codex)

- Commit with **`git-codex`** (signs with the Codex key).
- **Stage files by name** — never `git add -A` / `git add .`.
- **One commit per step; never amend a commit after its review handoff.**
- **Verbose, *why*-first commit body** — name the problem, the approach, the blast radius.
  A reviewer should understand the change from the message alone. This is the rule most
  often missed; an example follows.
- **`Fixes #N`** links the commit to its issue; keep the trailer for traceability.
- **Never push** — the human controls pushes and merges.

Example:

```
Require admin for bulk delete on kdms, cpls, and certs

The CRUD factory registered DELETE / with no role check, so any
authenticated user could wipe all KDMs/CPLs/certs in one request.
Add an optional bulk-delete middleware to the factory and opt these
three routers into requireAdmin; per-row deletes are unchanged.

Adds a regression test asserting 403 for role:user and 200 for admin.

Fixes #71
```

(`git-codex` appends `Co-Authored-By: Codex <noreply@openai.com>` automatically when the
message doesn't already carry a `Co-Authored-By:` trailer — don't hand-maintain it.)

<!-- OPT-OUT: if this project is Claude-only, there is no Codex executor and this file is
     informational only. -->
