# Adopt agentic-flow

Use `scripts/init.sh` from this scaffold repo to install the harness into a target project.
It wraps the low-level exporter, fills the project token, preserves existing files with
`.agentic-new` copies, and prints the doctor report when it finishes.

## Required Tools

- `bash`
- `make`
- `git`
- `jq`
- `perl`
- `gh`
- `git-claude`, unless the project opts out of Claude commits
- `git-codex`, unless the project is Claude-only or otherwise opts out of Codex execution
- `shellcheck` — `make test` fails without it
- `prek` — installs the Git hooks ([prek.j178.dev](https://prek.j178.dev))
- `gitleaks` — one of the two layers in the staged-secret hook

## Usage

```bash
scripts/init.sh /path/to/target-project --name my-project --stack node --yes
```

Flags:

- `--name <kebab>`: required for non-interactive runs; fills `CLAUDE.md` and `AGENTS.md`.
- `--stack generic|node|python|go|rust`: renders Makefile recipes from `profiles/`.
  `none` is a compatibility alias for `generic`. Without an explicit flag, manifest
  detection proposes a profile; it never overrides an explicit choice.
- `--claude-only`: records the opt-out from the default Claude/Codex split.
- `--git-init`: runs `git init` when the target is not already inside a git repo.
- `--yes`: non-interactive mode. Missing required flags fail instead of being guessed.
- `--dry-run`: delegates to `scripts/export.sh --dry-run` and writes nothing.

When stdin is a TTY and `--yes` is absent, `init.sh` prompts for missing flags. Each prompt
names the flag it fills, so an interactive run teaches the scriptable form.

## Setup

Interactive init ends with setup at the target's Git top level. To run it later,
open a terminal in that project and run `scripts/agentic-flow setup`.
Choose executor and reviewer CLIs, then defaults for new plans. Project station
assignments are staged for commit. A GitHub origin enables operator assignments
stored locally for that repository. The optional station probe launches each assigned
CLI once. Setup prints the equivalent commands for scripted runs.

## Adopting into an existing project

Existing projects are the normal case. The harness is intentionally non-destructive:
existing files that differ are preserved and the incoming harness copy lands beside them as
`<file>.agentic-new` (or a suffixed variant when that name is occupied). On a terminal,
`init.sh` shows each eligible candidate and lets you keep your file, take the incoming
file, edit yours, or defer. `--yes` and runs without a terminal leave the candidates for
you to resolve by hand. Always merge `.claude/settings.json` and `.codex/hooks.json` by
hand so you can preserve your existing hook registrations.

If an adoption is stuck with `.agentic-flow-candidate-version`, merge the candidates
into the active files, delete all candidate copies, then rerun `init.sh` with the same
options. Deleting all candidates for a path accepts its offer even if you made no changes
to the active file. The installed version is written once every candidate has been resolved.

Watch for blanket ignore rules before committing the harness. A rule like `.claude/` can
hide the exported hook configuration from git even though it exists on disk. Both
`scripts/doctor.sh --check` and `scripts/agentic-flow status` report manifest payload paths
that are git-ignored; fix the ignore rule or explicitly unignore the harness files before
you treat the adoption as complete.

## Verify

In a Git checkout, `init.sh` runs `prek install --scope repo -t pre-commit -t pre-push`.
The hooks live in the shared repository configuration, so every worktree runs them.
The hooks come from `.pre-commit-config.yaml`. The `secret-scan` hook there runs the
staged-secret scan. The `docs-index` hook checks the docs index when you stage a `docs/`
path. The `make-check` hook runs `make check` at every push. `init.sh` stops with an
install instruction when `prek` is missing.
If you used the low-level exporter or ran `git init` after adoption, install the hooks
before committing.

```bash
prek install --scope repo -t pre-commit -t pre-push
```

If you already have a `.pre-commit-config.yaml`, `init.sh` keeps it. Add the
`secret-scan` hook from the harness file to its `repos` list. `scripts/doctor.sh`
fails until the hook is there.

If you use a custom `core.hooksPath`, `init.sh` keeps it and does not run
`prek install`, because prek would write its shims into that directory. Call both
commands from your existing pre-commit hook and propagate the exit status:

```bash
/path/to/project/scripts/git-hooks/pre-commit || exit $?
prek run --hook-stage pre-commit || exit $?
```

If you used `core.hooksPath=scripts/git-hooks` before, `init.sh` and `agentic-flow
upgrade` unset it and install the prek hooks. To remove the hooks, run
`prek uninstall --scope repo -t pre-commit -t pre-push`.
For an intentional false-positive override, prefix the commit with
`AGENTIC_ALLOW_SECRET=1`.

`config/command-policy.tsv` generates native deny rules for Claude Code, Codex, and
OpenCode. These block pushes, merges, broad staging, and direct workflow writes in
agent sessions. Controller stations load their own rules. For interactive Codex,
install or refresh the rules in the Codex home used by that session.

```bash
mkdir -p "${CODEX_HOME:-$HOME/.codex}/rules"
cp config/stations/command-policy.rules "${CODEX_HOME:-$HOME/.codex}/rules/agentic-flow.rules"
```

Review and trust Codex's project hooks with `/hooks` after adoption and after hook changes
so the attached Git-directory guard, Stop gate, and SessionStart hook can run.

New adoptions receive a tracked `.agentic-flow-assurance` baseline of `standard`.
`scripts/assurance.sh status` reports the baseline and whether it came from the file or
the legacy default; `scripts/assurance.sh --check` validates it. Raise with
`scripts/assurance.sh set strict`. Lowering requires `--approved-by <human-identity>` and
`--reason <text>`, recorded in `.agentic-flow-assurance-audit` for review in the tracked
diff. The claimed approval is not authenticated by the CLI. Export and upgrade preserve
an adopter's baseline, including under `--force`. The assurance policy lives in
`METHODOLOGY.md` §2. Issue shape follows each spec's profile: Standard creates one work
issue, Strict creates a tracker plus step issues, and a spec without a profile keeps the
legacy tracker-and-steps shape. CI checks do not vary with assurance state.

`scripts/doctor.sh` is the verifier. It reports required tools, agent adapters, stack
profile, unresolved merge candidates, active/pending scaffold versions, Make targets,
command policy, the active pre-commit scan, hook wiring, CI posture, and docs-index freshness.

Run this in the target before committing the harness:

```bash
scripts/doctor.sh --check
make check
```

`make test-one F=<group>` runs one focused harness group when the scaffold itself is under
change: `export`, `contracts`, `hooks`, `plan-to-issues`, `lifecycle`, or `upgrade`.
`make test` still runs the complete suite plus `shellcheck`.

Adoption creates the commented project config at `.agentic-flow/config`. In an existing
checkout, run `scripts/agentic-flow config init` to create it or `config init --missing`
to append newly registered keys. Use `config list` or `config explain <key>` to see
effective values and their sources. Use `config set <key> <value>` and `config unset <key>`
to edit the project file, then review and commit the change. Operator-tier keys also
accept `--scope operator` or an `AGENTIC_FLOW_*` environment override. The operator
file lives under `${XDG_CONFIG_HOME:-$HOME/.config}/agentic-flow/config/<owner>/<repo>.conf`.

[`config/test-wall-ceilings.tsv`](config/test-wall-ceilings.tsv) sets the
allowed seconds for each self-test group and each controller and stations tag.
A focused run checks the group ceiling. Adding `S=<tag>[,<tag>…]` checks only
the selected tags. The full suite checks each shard and sums the tag shard
durations for each tagged group's ceiling. `make check` requires a ceiling for
every group and tag. Set `AGENTIC_MEASURE_EVENTS` to an absolute output file to
capture group and tag seconds. Raising a ceiling requires review. Include a
fresh measurement and explain the headroom in the proposed change.

[`config/test-budgets.tsv`](config/test-budgets.tsv) sets the fixture copy limits
for fast, full source, and full exported runs. Fixture overruns fail by default.
Set `budget.fixtures.mode=warn` in the project config to record them as warnings.
Wall overruns warn by default. Set `budget.wall.mode.local=stop` or
`budget.wall.mode.ci=stop` to enforce the wall limits in that context.
`budget.wall.scale` multiplies local ceilings, rounded up to whole seconds.
CI uses scale 1.0 and reads its budget policy from tracked files.

`scripts/doctor.sh` shows which budgets warn, where their modes came from, and
the ten most recent overruns. Warning records live in the Git common directory
under `agentic-flow/state/budget-overruns/`, which retains the newest 20 run files.
The GitHub Actions step summary shows “wall time not enforced” when its wall policy warns.

Agent context is intentionally progressive. Executors start from `AGENTS.md`, the issue,
the linked brief step, `CLAUDE.md` Stack profile/Gotchas, and live call sites/tests.
Planner and close-out work starts from `CLAUDE.md` plus the relevant template, Tracker,
issue states, review verdicts, CI evidence, and lifecycle output. Load `METHODOLOGY.md` by
referenced section, not by default.

States live in `METHODOLOGY.md` §6: executors use `brief`, `verify-step`, `handoff submit`;
reviewers use `packet`, `verify-step`, `handoff approve|bounce`; closers use `close-out prep|finish`.

## Controller setup

Set `owner=<human GitHub login>` in `.agentic-flow-review-policy` for andon.
Install the Codex station profile when Codex is assigned:

```bash
mkdir -p ~/.codex
cp config/stations/codex.config.toml ~/.codex/agentic-station.config.toml
```

Use `scripts/agentic-flow roles` to inspect effective assignments and their layers.
For example, `scripts/agentic-flow roles set reviewer claude --scope project` stages
that project choice; omit `--scope` for the operator layer, which overrides the project.
Use `roles manual reviewer` to work that station interactively with the Phase 1 commands;
`roles unset reviewer` removes the selected layer's override.

Before unattended `scripts/agentic-flow run <doc>`, the entry gate requires
`distinct-account`, working GitHub App tokens for executor, reviewer and approver,
and isolation preflight for each non-manual station. Install the profiles and configure
App identities below first. The gate also requires accepted risks for OpenCode and an
identical CLI/model pair. OpenCode has no OS network boundary: before using it unattended,
accept [opencode-station-network](docs/accepted_risks.md#opencode-station-network)
in the adopting project's risk register, or assign another CLI. Use supervised
`run <doc> --once` when the gate is not satisfied; it skips the entry gate and runs
one station. Answer andon, then run `ship <doc>` from the plan worktree when ready. For
a new PR, `ship` prepares and commits the close-out before its first push. If it stops
with a staged close-out, commit it before resuming `ship`. When resuming after CI or
final review, `ship` reuses a green `make test` and `make ship-gate` result for the same tree,
gate inputs, and harness version. It skips pushing when it confirms the destination branch has the
exact head. Use `ship <doc> --force-gate` to rerun the optional gate. Merge after the
shipping checks pass.

Use `scripts/agentic-flow run <doc> --detach` to run in the background. It reports
the controller's PID, log path, and status command after the controller takes the
lock. If the controller has already finished, the launch returns its exit code.
With `--json`, the result contains `pid`, `log`, `status`, and `finished_exit`
(`null` while running). The log captures both output streams and is capped at 16 MiB.

Add `--wait-human [<max-s>]` to keep the controller running on a resumable hold or
escalation, in the foreground or with `--detach`. Follow the next action in `status` to
clear the hold or record a decision. The controller picks up the change and resumes
in the same process. The resumable hold reasons are `station-escalation`,
`station-infrastructure`, `findings-incomplete`, and `plan-effect-pending`. The default
wait is 86,400 seconds per stop, with a maximum of 604,800 seconds. A timeout or a stop
that needs repair exits 10. `--wait-human` conflicts with `--once` and `--reconcile-only`.

Use `scripts/agentic-flow status <plan-id|doc>` to see the local controller and station
state, open holds, and the next action. Run it with `--watch` in a terminal to refresh
every five seconds, or pass an interval from 2 to 300 seconds. Use `--json` for a single
machine-readable snapshot. The plan view exits 10 when the next action needs a human
and 0 when a controller or station is working or the plan is closed.

For an identical effective CLI and model on both stations, add and approve this entry
in the project's `docs/accepted_risks.md` before unattended use:

```markdown
<a id="same-model-review"></a>
## Same-model review
**Status:** Accepted risk

Executor and reviewer use the same CLI and model, reducing independent model diversity.
Revisit when a suitable independent reviewer is available or review misses a defect.
```

The check compares CLI and model strings, not underlying models across different CLIs;
using different CLI/model strings does not prove independence.

## Versioning

`.agentic-flow-version` in the target holds `<semver>+<sha>` — e.g. `0.9.0+661d9da`. The
semver half (from this repo's `VERSION`) is what you compare against release notes; the
`+sha` half pins the exact commit an update was cut from, for tooling that needs it exactly.
`doctor.sh` reports both halves split apart. Re-running `scripts/export.sh` against a target
already on an older stamp writes `.agentic-flow-candidate-version` and leaves `.agentic-new`
merge candidates until you resolve them by hand — see `METHODOLOGY.md`'s header for the bump
policy.

`.agentic-flow-source` records where upgrades come from:

```text
origin https://github.com/wabkebab/agentic-flow
ref main
```

Fresh adoptions get this automatically when the source scaffold has a git remote. Projects
adopted before this file existed must back-fill it once, replacing the URL/ref as needed:

```bash
printf 'origin https://github.com/wabkebab/agentic-flow\nref main\n' > .agentic-flow-source
```

The ref is opaque data. It is `main` today, and can be a tag later.

## Upgrading

Adopted projects receive `scripts/agentic-flow`:

```bash
scripts/agentic-flow status
scripts/agentic-flow diff
scripts/agentic-flow upgrade
```

- `status` is offline and read-only. It reports the installed version, pending candidate
  version, unresolved `.agentic-new` files, stack profile, detected adapters, recorded
  source, and git-ignored payload paths, followed by a summary of local plans.
- `diff` fetches the recorded source/ref into a temporary cache and reports what would
  create, overwrite, or land as a merge candidate. It writes nothing. Use
  `scripts/agentic-flow diff --ref <tag-or-branch>` for a one-off comparison without
  changing `.agentic-flow-source`.
- `upgrade` fetches and applies the recorded release. It keeps local customizations
  when upstream is unchanged. When both sides changed, a terminal run offers to
  keep your file, take the incoming file, edit yours, or defer the candidate.
  It also adds missing config keys as comments. Pending candidates or guard
  activation leave the incoming version in `.agentic-flow-candidate-version`.
- Use `upgrade --yes` for unattended runs. Merge candidates by hand and run
  `scripts/agentic-flow upgrade --merged <path>` for each resolved path, then
  rerun upgrade. Merge `.claude/settings.json` and `.codex/hooks.json` by hand
  on either path.

When upgrading from 0.21, rerun `scripts/agentic-flow upgrade` in a terminal
after the first upgrade to get the walk. If you customized `scripts/agentic-flow`
and it has a candidate, merge it first and run
`scripts/agentic-flow upgrade --merged scripts/agentic-flow` before rerunning.

The 0.20.0 upgrade uses the fetched release's migration to activate the native rules and
verify the Git pre-commit path before retiring the corresponding legacy hook entries.
If it reports pending activation, check the hook and Codex rules, then run
`scripts/doctor.sh --check`. [Verification steps](#verify)

If docs changed, review the result and run `scripts/docs-index.sh`.

`upgrade` also records the source it last applied in `.agentic-flow-source-applied`. If the
origin in `.agentic-flow-source` later changes, upgrade stops until you inspect the change
and rerun with `--force`.

## Removing the harness

Run `agentic-flow clean <plan-id>` for any remaining plans and review `git diff --cached`
until the index is clean. From the main checkout, preview the removal with
`scripts/agentic-flow uninstall` and answer `n` at the prompt. Run
`scripts/agentic-flow uninstall --yes` to stage the listed deletions. Add `--keep-docs`
to keep the harness documentation, or `--remove-project-state` to include tracked project
settings. Older installs can use `--claim-adoption` to include pristine files added by
their adoption commit. Use the same options in the preview and apply.

Review `git status` and `git diff --cached` before committing. To roll back before
changing branches or committing, run the printed `bash <receipt>.undo` command. It
fills in missing index entries and files. If it reports a partial undo, fix the listed
cause and run the same command again. Keep the receipt until the staged result is settled.

Review the printed commands for untracked harness files, Git config and refs, and shared
Git state before running any of them. The ledger holds the only copy of the plan journal.
Use the reference report and outside checklist to review kept files, CI, and GitHub setup.
If apply reports a file still present with different content or mode, inspect it before
deciding how to proceed.

Run no other harness or Git-writing commands during apply or undo. Concurrent writes
can occur after preflight, and apply verifies only the listed paths against the recorded
commit. Review the entire index before committing.

## CI

`templates/ci/ci.yml` is exported **inert** — adoption never activates a workflow on its
own. Copy it to `.github/workflows/ci.yml`, fill the `<ANGLE-BRACKET>` spots, and make
**`CI gate`** the only required status check in branch protection. `templates/ci/deploy.yml`
is the optional deploy counterpart; read its runbook comment before enabling it. See
`templates/ci/README.md` and the [CI/CD reference](docs/reference/ci-cd.md).

The CI template includes carry-forward for green App checks. It reuses a result only
when the PR merge checkout has the same tracked App inputs and links the source run.
To extend the bookkeeping list, add negated path globs to `app` in the active workflow's
`changes` job path filter. Keep App inputs and payload files out of those globs. Extend
the Docs filter to cover the new paths and run any checks that can fail on those paths in
the Docs job. The App input key reads the same bookkeeping list from the active workflow.

Run `scripts/export.sh` from the source scaffold for low-level installs or update
candidates. It is intentionally source-only; adopted projects receive runtime checks and
profiles, not another installer.

Existing adopters must add reviewer, executor and approver login lines to
`.agentic-flow-review-policy`, including in single-operator mode. One login may
hold all three roles. Initialize new projects with `--owner-login <login>`;
otherwise init uses `gh api user --jq .login`.
For direct `scripts/export.sh` installs, replace the owner-login tokens in all
three policy role lines with GitHub logins before running doctor or the gates.

## GitHub App role identities (optional)

The `executor` implements steps and the `reviewer` reviews them. The `approver` is
the planner/closer identity, distinct from `--approved-by`, which names the human
who approved the plan. Switching to `distinct-account` is an adoption decision
that removes the `accepted-risk=` line from the policy.

1. Register three GitHub Apps, one per role. Disable webhooks if unused. Give each
   only repository permissions **Issues: write**, **Pull requests: write**,
   **Contents: read**, **Metadata: read**. For approver shipping, grant the
   approver App **Contents: write** and **Actions: read**. Install each using **Only select
   repositories**, selecting the target repository. Record its numeric App ID,
   installation ID and bot login (`app-slug[bot]`).
2. Generate each App's RSA private key and store it in the workstation keychain,
   never in the repository or identity TSV. On macOS, use
   store a single-line base64 encoding through `security`'s stdin protocol:

   ```bash
   printf 'add-generic-password -U -s execute-key -a "%s" -w "%s"\n' \
     "$USER" "$(openssl base64 -A < /path/to/downloaded.pem)" | security -i
   ```

   On Linux, store the raw PEM with
   `secret-tool store --label="Executor App" service agentic-flow key-ref execute-key < /path/to/downloaded.pem`.
   Use separate key-ref names for reviewer and approver. Remove downloaded key
   files after confirming keychain access.
3. Create `${XDG_CONFIG_HOME:-$HOME/.config}/agentic-flow/identities/<owner>/<repo>.tsv`.
   Each row has five **tab-separated** fields, with no header (comments start `#`):
   `role`, `login`, `app-id`, `installation-id`, `key-ref`. For example, an executor
   row contains `executor`, `execute-app[bot]`, its numeric App ID, its numeric
   installation ID, and `execute-key`. Add one row for each role.
4. Put those canonical bot logins into their corresponding role lines in
   `.agentic-flow-review-policy`, preserving its workflow and identity-mode rules.
   `distinct-account` rejects a reviewer overlapping executor or approver. Run
   `scripts/agentic-flow token executor --check`, repeat for reviewer and approver,
   then run `scripts/doctor.sh --check` to check all roles.

Minting requires `openssl`, `curl`, `jq`, `git` and the platform keychain tool.
The request selects the repository and its permissions explicitly, following
[GitHub's installation-token interface](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app).
Every mint validates returned scope and expiry. `--check` prints no token; without
it, the command prints the token to stdout for an in-memory caller. The command
never persists keys, JWTs or tokens. Do not redirect them to files.

A missing role returns 6 (`no identity`). A configured identity that cannot mint
returns 5 and never falls back to ambient credentials. Only callers may use an
ambient login after exit 6, and only if it holds the role in the policy. Doctor
skips identity checks quietly when no operator file exists. `--scope repo` remains
portable and never reads the keychain or mints tokens.

REST comment authors use `slug[bot]`; GraphQL and `gh issue view --json comments`
can use `slug`. The hook reads REST user types and lifecycle requests GraphQL
`__typename`. Both share a normalizer that adds `[bot]` only for a typed Bot,
keeping a human with the same slug separate.

### Approver shipping

In the repository's ruleset settings, create an **Active** branch ruleset targeting the
default branch and enable **Restrict updates**. Add only **Repository administrators** to
the bypass list in **For pull requests only** mode. Keep the approver App off the bypass
list. GitHub must report the update rule as effective on the default branch and report
`current_user_can_bypass=never` for the approver's Contents: write token.

From an approved plan worktree, run
`scripts/agentic-flow approver-ship <doc> --check-guard`. It prints the effective update
rule, its ruleset ID, the bypass value, and the count of policy workflow runs visible
to the approver read token. Check this on a private adopter repository to verify
**Actions: read**. An App with bypass access must fail the guard. If testing bypass
in a repository you administer, remove the App from the list before enabling approver
shipping.

Use `scripts/agentic-flow setup` to choose who pushes the plan branch. The settings
take effect after they land on the default branch. The approver then runs
`scripts/agentic-flow approver-ship <doc>` from the plan worktree. With
`ship.push=human`, the human runs `ship` to push the exact head and open the PR
before the approver can continue. The human merges PRs into the default branch.
