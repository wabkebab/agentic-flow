<!-- TRIAGE (first pass · 2026-11-15 · revised 2026-12-02) -->
> **Type:** Feature · **Status:** 🟦 Proposal
> **Assurance:** Strict
> Part 1 of the signing follow-up: every commit is signed by its role's key, and lifecycle and CI check that, so a step commit proves the executor's key made it. Revision 2 (2026-12-02, owner request) makes signing optional (`signing=off` by default and quiet). One operator file outside the repo maps roles to keys and is shared by every repo on the machine. `agentic-flow setup` turns signing on, reusing that file. The committed `.agentic-flow-signers` file and the `signing=` policy line stay. Revision 3 (2026-12-02) answers the first review. The bootstrap PR is checked explicitly against its own signers file, then again from `main` after the merge. The CI check runs the base branch's workflow and verifier, never the PR's. Signing needs executor and approver keys. The CI range comes from the PR's own base. Phase 2 (`0.16.0`) and the identity flip have merged, and Phase 4 is done, so the ordering gate is met. It still waits on the 1.0 brief and approval. Part 2 (role-neutral contracts and labels) is Phase 4's R-22. Draft for approval; nothing is executed.

# Feature — Role-signed commits

## Tracker
- [ ] r-1 — signers file, policy line, shared operator signing file and `git-as` — open
- [ ] r-2 — signing in `setup` and `doctor` — open
- [ ] r-3 — lifecycle checks each range's signer — open
- [ ] r-4 — CI rejects unsigned and unknown-signer commits — open
- [ ] r-5 — controller stations sign as their role — open
- [ ] r-6 — turn signing on here and route the contracts — open

---

# Part A — Analysis

## Goal

Every commit in this repo is already signed: `git-claude`, `git-codex` and `git-opencode` each sign with their own SSH key. Nothing checks those signatures. GitHub shows them as Unverified (reason `no_user`), because the local signing address belongs to no GitHub account. Locally, `git log --format=%G?` errors because no allowed-signers file is configured. So a step commit made by the wrong wrapper, by hand, or unsigned would pass every gate.

This pass makes signatures evidence for adopters who want it. Each role has a published public key. Lifecycle checks that every commit in a step's range was signed by the executor key, and that plan and close-out commits were signed by the approver key. CI rejects unsigned commits and commits from unknown keys. The key follows the role, not the vendor, so a Claude executor under Phase 2's `roles` still signs as the executor.

Signing is **optional**. An adopter who never turns it on sees no new file, warning or check. Turning it on is one `setup` answer. Private keys and the role-to-key map stay outside the repo, in one operator file that every repo on the machine reuses. A second repo does not ask for keys again.

## Current state

| What | State on 2026-12-02 | Where |
|---|---|---|
| Wrappers | `git-claude` (Claude, `claude_agent_key`), `git-codex` (Codex, `codex_agent_key`), `git-opencode` (opencode, `opencode_agent_key`). Each sets name, email and an SSH signing key. They live in the operator's `~/.local/bin` and are not in the repo. | operator machine; `~/.claude/CLAUDE.md` |
| Signatures | Present on the agent commits, and none can be verified, because no `gpg.ssh.allowedSignersFile` is configured. | `git log --format='%G? %an'` |
| Gates | Lifecycle checks ancestry (G-2), verdict authors and CI, but not who signed a commit. No CI job checks signatures. | `scripts/lifecycle-status.sh`, `.github/workflows/ci.yml` |
| Contracts | `CLAUDE.md` says commit with `git-claude`, and `AGENTS.md` with `git-codex`, so the vendor names the key. | root and template contracts |
| Stations | Controller stations commit with plain `git commit` inside `launch_station`'s environment, so they are unsigned unless that environment sets signing. | `scripts/lib/launch.sh` (`launch_station`, `launch_preflight`) |
| Setup | `agentic-flow setup` prompts for station CLIs, plan-tier keys and shipping permissions, writes through `roles set` and `config set`, and prints the commands it ran. | `scripts/lib/setup.sh` |

## Proposed approach

### Option A — role keys in an allowed-signers file, checked by lifecycle and CI (recommended)
- A committed `.agentic-flow-signers` file in the `ssh-keygen` allowed-signers format maps role principals to **public** keys. It exists only once signing is turned on.
- `signing=required|off` in `.agentic-flow-review-policy` switches enforcement. Absent means off.
- One operator file outside the repo, `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`, says which local key signs for each role. Every repo on the machine reads the same file.
- `scripts/git-as <role>` signs with that key. Lifecycle checks the signer per range, and CI checks that every commit has a known signer.
- `setup` turns it on: it reuses or fills the operator file, writes the signers file from it, and sets the policy line.
- No new trust root, nothing secret in the repo, and it works offline and in CI.

### Option B — have the GitHub Apps create commits through the API
GitHub signs those commits, and they show as Verified under the bot's name. It needs Contents write for the executor App, which reverses the rule that no agent token can push. It also moves commit creation off the local worktree. Rejected.

### Option C — GitHub's Verified badge only
Register the agent keys on the owner's account. The commits would then verify as the owner, which erases the roles. Rejected.

**Recommendation:** Option A.

### Decisions this brief makes (veto at approval)

1. **Ordering is met.** Stations commit inside `launch_station`'s environment (Phase 2, merged at `0.16.0`), and R-5 extends it.
2. **Keys follow roles.** The principals are `executor`, `reviewer`, `approver` (planner and closer) and, optionally, `owner` (the human). On this machine, executor = `codex_agent_key`, approver = `claude_agent_key` and reviewer = `opencode_agent_key`, so every existing wrapper keeps producing valid signatures and no new key is needed.
3. **Commits are attributed to the role's App.** `git-as` sets author and committer to the name and email in the operator file. For this repo those are the role App's bot name and noreply address, so GitHub links each commit to the same bot that posted its handoff. The badge stays Unverified, because GitHub cannot hold a key for a bot. That is cosmetic; the harness check is what counts.
4. **Optional and quiet when off.** `signing=off` is the default for adopters and for an absent line. When off, doctor prints one informational line, lifecycle prints "signatures: not enforced", the CI job skips with a notice, and `git-as` still works but is not required. No warning asks the adopter to turn it on. This repo turns it on in R-6.
5. **One operator file, shared across repos.** The role-to-key map is per machine, not per repo: `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`. Private keys stay where they are (`~/.ssh` or `ssh-agent`), and the file names only public-key paths. A second repo's `setup` finds the file, shows the roles it already covers and reuses them. The signers file is generated from it, so the public keys are the same in every repo. To share the file across machines, the operator syncs or symlinks it; the harness does not.
6. **Keys must sign without a prompt.** Unattended stations cannot answer a passphrase prompt, so each role key is either in `ssh-agent` or has no passphrase. That is recorded as an accepted risk in R-6. Separately, as with the App keys, any process running as the operator can sign as any role.
7. **Setup does not generate keys.** It lists the `~/.ssh/*.pub` files it finds and accepts a path. If none fits, it prints the `ssh-keygen -t ed25519` command and leaves the role unset. Generating keys would add passphrase and overwrite handling for a one-time step.
8. **Required roles are executor and approver.** They are the roles that commit in a plan. `signing=required` needs both: in the signers file (`make check`), in setup before it writes the policy line, and in doctor on any machine that runs the harness for the repo. `reviewer` and `owner` are optional. When present, they are validated the same way. A required role that later fails its probe on an enabled repo fails doctor, `git-as` and the executor station preflight, naming the role. Nothing turns the policy off automatically; that stays a human decision through `setup` or `signing mode off`.
9. **The trusted signature check runs the base's code, not the PR's.** `ci.yml` runs on `pull_request`, so a PR controls its own jobs and could change the verifier that reports its verdict. The signature check is therefore a separate workflow, `commit-signatures.yml`, on `pull_request_target`. GitHub runs the base branch's copy of that workflow. It checks out the base SHA, fetches the PR head as data only, and runs the base's `signing.sh` against the base's signers file and policy. It executes no PR code, uses no secrets and has `contents: read` only. Lifecycle, run locally from the plan branch, keeps its own signer check for honest mistakes, but the authority for "every commit is signed by a known role" is this base-run check. Under `signing=required` at the base, lifecycle's CI evidence requires the `commit signatures` check to have passed on the PR head.
10. **Bootstrap is checked explicitly, then from `main`.** The PR that turns signing on cannot be enforced from its own merge base, where signing is still off, and its base has no `commit-signatures.yml` to run. That PR is instead checked with `agentic-flow signing check` over its full range against the signers file it proposes, and the output goes in the close-out commit body. After the merge, the same command runs from `main` over the merged range, now reading the base's committed signers file and policy. The first plan after it is the first one enforced end to end, and its close-out records that.

## Interface (before the implementation)

```
.agentic-flow-signers                   project-owned, committed, public keys only
  exists only after signing is turned on; written by `agentic-flow signing publish`
  ssh-keygen allowed-signers format, one line per key:
    <role>@agentic-flow namespaces="git" <key-type> <base64-public-key> [comment]
  role ∈ executor | reviewer | approver | owner
  a role may list more than one key (rotation); a key may not appear under two roles
  `make check` validates it when present: known principals, namespaces="git", parseable
    public keys, no private-key material, no duplicate key across roles; under
    signing=required, at least one executor and one approver key (decision 8)
  real public keys are allowed here and only here; fixtures generate theirs at run time

.agentic-flow-review-policy
  signing=required|off                  new; absent = off
  read from the merge base by lifecycle and CI, so a branch cannot turn its own check off

operator signing file (never in the repo; one per machine, shared by every repo)
  ${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv
    role  key-path  name  email
    key-path: the public key whose private half is in ssh-agent or next to it
    name/email: what author and committer show (decision 3; any value is accepted,
      the signature is what is checked)
  a role without a row simply cannot sign; other roles still can

agentic-flow signing                     non-interactive forms; setup prints these
  signing [show] [--json]                operator rows, this repo's signers file and
                                           policy, and whether each role's key matches
  signing role <role> <public-key-path> [--name <n>] [--email <e>]
                                         adds or replaces one operator row (shared)
  signing publish                        writes .agentic-flow-signers from the operator
                                           rows; never removes a key the file already
                                           lists unless --prune is given (rotation)
  signing mode required|off              writes the signing= policy line; `required`
                                           refuses while the signers file is missing or
                                           lacks an executor or approver key
  signing check <base> <head> [--signers-at <rev>] [--json]
                                         runs signing_check_range over (merge-base, head]
                                           with the role each range needs (as lifecycle),
                                           or any known role with --any; reads the signers
                                           file at <rev> (default: the merge base). Used
                                           for the bootstrap PR and its post-merge check
                                           (decision 10)
  exit 0 ok · 1 a commit failed · 2 usage or invalid value · 5 I/O ·
    6 no operator row for a required role

agentic-flow setup                       new section after shipping permissions
  "Sign commits by role? [off/required]" defaulting to the current policy
  on required: shows each role's operator row (marked "shared" when it came from
    another repo), offers ~/.ssh/*.pub for roles without one, then runs
    `signing role …` and `signing publish`
  probes executor and approver (required) and any optional role with a row; only when
    both required roles have a row and probe clean does it run `signing mode required`;
    otherwise the policy is left as it was and setup names each missing or failing role
  on off: `signing mode off` only; the operator file and signers file are kept

doctor, when signing=required
  fails if the signers file lacks an executor or approver key, if this machine's
    operator file has no row for either, or if either row's key is not in the signers
    file under its role or cannot sign without a prompt; optional roles with a row are
    checked the same way; nothing changes the policy
doctor, when signing=off: one informational line

scripts/git-as <role> <git args…>
  git with user.name, user.email, gpg.format=ssh, commit.gpgsign=true and
    user.signingkey set from the operator row for <role>
  on `commit`, verifies that the new commit's signer principal is <role>@agentic-flow
    against .agentic-flow-signers, and exits 1 naming the mismatch if not (the commit
    stays, unpushed, for the human to amend)
  no operator row for <role> → exit 6 naming the file; never commits unsigned
  keeps the Co-Authored-By trailer behavior of today's wrappers

scripts/lib/signing.sh
  signing_principal <commit>   → <role> | unsigned | unknown | bad
    git verify-commit against .agentic-flow-signers as it stands at the merge base,
    never at the commit under review, so a branch cannot add its own key and sign
    with it; then `ssh-keygen -Y find-principals` for the principal
  signing_check_range <base> <head> <role>   → ok | the first failing commit and why

lifecycle-status.sh, when signing=required at the merge base (R-3)
  coverage ranges as G-2 and close-out attestation already define them:
    plan-approval range        → approver
    step k (prev head, head]   → executor
    close-out delta            → approver or owner
  any commit outside its range's role → BLOCKED "commit <sha12> signed by <principal>,
    expected <role>"; merges in the range keep today's NEEDS-REVIEW
  CI evidence also requires a passing `commit signatures` check on the PR head
  signing=off → one line "signatures: not enforced"

Workflow `.github/workflows/commit-signatures.yml` (R-4), check `commit signatures`
  on: pull_request_target; permissions: contents: read; no secrets (decision 9)
  GitHub runs the base branch's copy of the workflow; it checks out
    github.event.pull_request.base.sha, fetches github.event.pull_request.head.sha as
    data only (no checkout of PR files, no PR code executed), and runs the base's
    `scripts/lib/signing.sh`
  range: every non-merge commit in merge-base(base.sha, head.sha)..head.sha, so a PR
    into a release branch or a non-`main` default branch uses its own base
  signer principal must be any role in the base's .agentic-flow-signers; unsigned or
    unknown → fail naming the commit
  skipped, with a notice, when the base's policy says signing=off or the base has no
    signers file
  separate from `ci.yml`'s `CI gate`, because a pull_request_target run cannot feed a
    pull_request job; lifecycle requires it on the PR head under signing=required

Station launch environment (R-5)
  when signing=required: GIT_CONFIG_COUNT entries add gpg.format=ssh,
    commit.gpgsign=true, user.signingkey, user.name and user.email for the station's
    role, from the operator signing file
  the controller's claimed-head checks add: every commit in base_head..head is
    signed by the station's role principal; otherwise the bad-claimed-head andon
  the reviewer station never commits, so it needs no key in its environment
  signing=off → the environment and checks are unchanged
```

## Threat model (one paragraph)

The signers file holds public keys only. The private keys stay in the operator's `~/.ssh` or `ssh-agent`, and the operator signing file outside the repo names only their public halves. Reading the signers file and the `signing=` line from the merge base stops a branch from adding its own key, or turning the check off, and then passing. A change to either therefore lands only on the base branch, after review. The CI check also runs the base's workflow and verifier (decision 9), so a PR cannot change the code that judges it. The PR's commits are only read as Git objects, which is the safe use of `pull_request_target`. Lifecycle runs from the plan branch's own scripts, so its signer check catches mistakes but is not that boundary. Sharing one operator file across repos shares no secret: each repo still gets only the public keys it publishes. A key compromised in one repo is compromised in all of them, as it already is with today's global wrappers. What a valid signature proves: the commit was made with that role's key on a machine holding it. What it does not prove: which model wrote the content, or that the operator's other processes did not use the key. Every role key sits on one machine, like the App keys (Phase 1's threat model, unchanged). The value is catching honest mistakes, such as a hand-made commit in a step range, the wrong wrapper, an unsigned station commit, or a rebased commit signed by someone else. It also gives CI a provenance check it can run without secrets. Passphrase-less or agent-held keys are needed for unattended runs (decision 6).

## Failure behavior

| External call | On timeout | On malformed response | On partial success |
|---|---|---|---|
| `git verify-commit` / `ssh-keygen -Y` | n/a (local) | malformed signature → `bad`, BLOCKED | n/a |
| signers file at the merge base missing under `signing=required` | n/a | missing or invalid → lifecycle UNVERIFIED and the CI job fails, naming the file | n/a |
| operator signing file missing or unreadable | n/a | malformed row → exit 2 with `file:line`; `git-as` and a required station preflight fail, naming the file | n/a |
| `git-as` signing (`ssh-keygen -Y sign` through git) | agent not reachable → git fails; `git-as` exits 1, no commit | n/a | committed but signer mismatch → exit 1 naming it; nothing pushed |
| setup's dry signing probe | time-boxed; reports "needs agent" for that role | n/a | the policy line is written only after executor and approver both probe clean |
| a required role's probe fails on an already-enabled repo | time-boxed | n/a | doctor, `git-as` and the executor station preflight fail naming the role; the policy is not changed |
| `commit-signatures.yml` fetch of the PR head | the job fails, naming the fetch | n/a | n/a |

Bounds: one `verify-commit` per commit in the PR range; CI's range is bounded by the PR's commit list (GitHub's 250-commit page, refuse above it). The operator file is ≤ 64 KiB and ≤ 256 lines, like the config files.

## Out of scope / What NOT to build in this pass

- Role-neutral contracts, role-named labels and a non-Claude planner: Phase 4's R-22.
- GitHub's Verified badge for agent commits (Options B and C).
- Generating keys in `setup` (decision 7) and syncing the operator file across machines.
- Per-repo name or email overrides on top of the shared operator file.
- Signing tags or releases.
- Re-signing or re-checking history before this pass: checks cover each pass's own range only.
- Removing the operator's global wrappers: they keep working in other projects. In a repo with `signing=required`, contracts route to `git-as`.

## Open questions

- Does `git verify-commit` report the principal the same way across git 2.34 to 2.55 and OpenSSH 8.x to 10.x? R-3 pins the behavior with fixtures generated at test time, using `ssh-keygen` from the runner's own toolchain.
- Should `owner` signatures be accepted inside a step range for a human hand-fix? The brief says no: a human fix in a step range is an executor job or a re-plan. Say so at approval if you disagree.

---

# Part B — Implementation Brief

> **Audience:** the implementing agent (Codex). Foundations first, then setup, then the gates, then the station, then enforcement. One logical commit per step; stage files by name; why-first commit bodies.

```agentic-flow-plan
id: role-signing
profile: strict
tracking: Plan: Role-signed commits
branch: role-signing
steps: r-1 r-2 r-3 r-4 r-5 r-6
```

## Prerequisite
Phase 2 (`feature-line-controller.md`, tracker #138), the identity flip (tracker #146) and the setup wizard (`feature-setup-upgrade-wizard.md`) are merged. Otherwise stop and tell the human.

## Branch
Base: `main`. One branch and one PR: `role-signing`. Each step is one commit with `Fixes #N`. Review fixes land as new commits; never amend after a handoff.

## Invariants
- Bash 3.2; payload membership in `config/payload.tsv` only. `.agentic-flow-signers` is project-owned and never a payload destination.
- No key material in any committed fixture or test: tests generate throwaway keys with `ssh-keygen` at run time (see `CLAUDE.md` Gotchas on credential-shaped strings). No committed file contains a private key. Real public keys are allowed only in this repo's `.agentic-flow-signers`, which `make check` validates.
- The signers file and the `signing=` line are always read from the merge base, never from the commit under review, except by `signing check --signers-at` for the bootstrap PR (decision 10).
- The trusted CI check executes only the base's code. `commit-signatures.yml` never checks out PR files and never runs a script from the PR head.
- Tests point `XDG_CONFIG_HOME` at a temporary directory and never read or write the operator's real signing file.
- With `signing=off` or no signers file, every existing test passes unchanged.
- Hermetic tests; no network in `make test`.

## Definition of done (whole brief)
- Every step's DoD is met. `make check`, `make test`, `make build` and `scripts/doctor.sh --check` are green here and in a fresh export.
- All thirteen acceptance scenarios below pass as tests.
- Bootstrap (decision 10): before close-out, `agentic-flow signing check <base> <head> --signers-at <head>` passes over this PR's full range, with every step commit signed by the executor principal and every plan and close-out commit by the approver principal. Its output goes in the close-out commit body; the post-merge result goes in a comment on the tracking issue. After the merge, the same command passes from `main` with the default `--signers-at`.

## Acceptance scenarios (written at Spec; the executor does not edit these)
1. **Role per range.** In a fixture plan, every step commit signed by the executor key gives READY. One step commit signed by the approver key gives BLOCKED, naming the commit, `approver` and the expected `executor`.
2. **Unsigned and unknown.** An unsigned commit in a step range is BLOCKED "unsigned". A commit signed by a key missing from the signers file is BLOCKED "unknown signer".
3. **Branch cannot add its own key or turn the check off.** A branch adds a new key under `executor` to `.agentic-flow-signers` and signs a step commit with it. Another branch sets `signing=off` and adds an unsigned step commit. Lifecycle and the CI job reject both, because they read the signers file and the policy from the merge base.
4. **Close-out delta.** Close-out commits signed by the approver or the owner pass. One signed by the executor is BLOCKED.
5. **Off by default and quiet.** In a fresh export with no `signing=` line and no signers file, lifecycle prints "signatures: not enforced", the CI job skips with a notice, doctor prints one informational line and no warning, and nothing else changes.
6. **`git-as`.** `git-as executor commit` produces a commit signed by the executor principal, with the configured name and email and the trailer. With no operator row it exits 6 and creates no commit. With a key that the signers file lists under another role, it exits 1 naming the mismatch.
7. **CI job.** On a fixture PR range, an unsigned non-merge commit fails `commit signatures` naming it. A clean range passes. Merges are skipped. A fixture PR into a non-`main` base branch takes its range from that base's SHA, not from `main`.
8. **Station signs as its role.** Under the controller, with a fake executor station on claude and `signing=required`, the station's `git commit` is signed by the executor principal, not by a vendor key. A station commit signed by any other principal raises the bad-claimed-head andon, and no submit is posted.
9. **Signers file validation.** `make check` fails on an unknown principal, a missing `namespaces="git"`, a key listed under two roles, or private-key material in the file.
10. **Shared across repos.** Two fixture repos share one `XDG_CONFIG_HOME`. `setup` in the first fills the operator file and turns signing on. `setup` in the second asks no key question, marks each role "shared", and writes a signers file with the same public keys. Neither repo's tree contains the operator file or any private key.
11. **Setup on and off.** `setup` answering `required` runs `signing role`, `signing publish` and `signing mode required`, and prints them. A required role whose key fails the dry probe leaves the policy at `off` and names the role. Answering `off` runs only `signing mode off` and keeps both files.
12. **PR changes the verifier.** A fixture PR edits `scripts/lib/signing.sh` to report every commit as signed, edits `commit-signatures.yml` to skip, and adds an unsigned commit. The check, run as the base's workflow with the base's verifier, still fails and names the unsigned commit.
13. **Missing required role.** Setup with operator rows for executor and reviewer only (no approver) does not write `signing=required` and names `approver`. In a repo already at `signing=required`, removing the approver row, or making its key fail the probe, fails doctor and `git-as approver`, each naming `approver`, and the policy line is unchanged. `signing mode required` and `make check` refuse a signers file with no approver key.

## Verification commands
```bash
make check
make test-one F=signing
make test-one F=lifecycle
make test-one F=stations
make test
make build
scripts/doctor.sh --check
```

---

## R-1 — Publish role keys from a shared operator file and sign with `git-as`
**Why first:** every later step reads the signers file, the policy line and the operator file, and every commit from here on can use `git-as`.

**Approach:**
1. `.agentic-flow-signers` format and validation in `make check` when the file is present, per the Interface.
2. The `signing=` policy key in the review-policy parser. Absent means off.
3. The shared operator file at `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`, its parser in `scripts/lib/signing.sh`, and `agentic-flow signing show|role|publish|mode`.
4. `scripts/git-as`, reading the operator row for its role.
5. A new `signing` test group in `scripts/tests/signing.sh`, wired into `self-test.sh` and the `Makefile` usage line.

**DoD:** scenarios 6 and 9 pass, and so does the non-interactive half of scenario 10 (`signing role` once, `signing publish` in two repos gives the same keys).
**Verify:** `make test-one F=signing` and `make check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** a literal key landing in a fixture (generate at test time); a test touching the real operator file (pin `XDG_CONFIG_HOME`); `git-as` silently falling back to unsigned; `publish` dropping a rotated key without `--prune`.
**Commit:** `Publish role keys from a shared operator file and commit through git-as`

---

## R-2 — Turn signing on from `setup` and report it in `doctor`
**Why second:** setup is the adopter's way in, and later steps can then be tested from a configured fixture.

**Approach:**
1. A signing section in `scripts/lib/setup.sh` after shipping permissions, per the Interface. It writes only through `agentic-flow signing …` and prints those commands, as setup does for `roles set` and `config set`. It writes `signing=required` only after executor and approver both have a row and probe clean (decision 8).
2. A dry signing probe (`ssh-keygen -Y sign` of a fixed string, time-boxed) shared by setup and doctor.
3. Doctor: under `off`, one informational line. Under `required`, the checks in the Interface: the required roles in the signers file and in this machine's operator file, each key under its role, and a clean probe. Optional roles with a row are checked the same way. Doctor never changes the policy.

**DoD:** scenarios 5 (the doctor half), 10, 11 and 13 pass. Existing setup tests pass unchanged when the signing answer is the default.
**Verify:** `make test-one F=signing` and `scripts/doctor.sh --check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** a passphrase prompt hanging setup or doctor (time-box and report "needs agent"); writing `signing=required` before every needed role probes clean; setup's non-terminal path printing stale command forms.
**Commit:** `Turn role signing on from setup and report it in doctor`

---

## R-3 — Check each range's signer in lifecycle
**Why third:** it is the gate that gives the signatures meaning.

**Approach:**
1. `signing_principal` and `signing_check_range` in `scripts/lib/signing.sh` per the Interface, reading the signers file and the policy line from the merge base. `agentic-flow signing check` wraps them, with `--signers-at` for the bootstrap case.
2. Lifecycle applies them to the ranges G-2 and close-out attestation already compute: plan approval → approver, steps → executor, close-out delta → approver or owner. No new range logic.
3. With `signing=off`, one informational line and no change in verdicts.

**DoD:** scenarios 1–5 pass, the CI half of scenarios 3 and 5 excepted (R-4). Every existing lifecycle fixture passes unchanged under `signing=off`.
**Verify:** `make test-one F=signing` and `make test-one F=lifecycle`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** reading the signers file or policy from HEAD (scenario 3); git-version differences in `%GS` (pin with generated fixtures); a merge commit in the range (keep today's NEEDS-REVIEW).
**Commit:** `Check that each lifecycle range was signed by its role`

---

## R-4 — Reject unsigned and unknown-signer commits in CI
**Why fourth:** CI is the check that runs without the operator's machine.

**Approach:**
1. `.github/workflows/commit-signatures.yml` on `pull_request_target`, per the Interface and decision 9: base checkout, head fetched as data, the base's `signing_check_range` with "any role" over the PR's own base and head SHAs. Pin actions per `check-action-pins.sh`.
2. The same workflow in `templates/ci/` for adopters, skipping with a notice when the base's policy says `signing=off`.
3. Lifecycle's CI evidence requires a passing `commit signatures` check on the PR head when the base has `signing=required`.

**DoD:** scenarios 7 and 12 and the CI halves of scenarios 3 and 5 pass against fixtures, which run the workflow's script with the base and head as separate checkouts. The workflow does not run on this PR, because its base has no copy (decision 10).
**Verify:** `make test-one F=signing` and `make check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** checking out or executing anything from the PR head under `pull_request_target` (fetch the head ref only, never `actions/checkout` with the head ref); a shallow fetch missing the merge base (fetch depth); fork PRs (no secrets are used, so they run the same).
**Commit:** `Reject unsigned and unknown-signer commits in CI`

---

## R-5 — Sign controller station commits as the station's role
**Why fifth:** it extends the station launch environment, and the gates that check it exist by now.

**Approach:**
1. Under `signing=required`, add the signing entries to `launch_station`'s environment from the operator signing file, keyed by station role, never by CLI.
2. Add the signer check to the controller's claimed-head checks.
3. `launch_preflight` fails an executor station whose role has no operator row or cannot sign without a prompt.
4. Under `signing=off`, nothing changes.

**DoD:** scenario 8 passes. The station scenarios still pass with signing off and with signing configured.
**Verify:** `make test-one F=stations` and `make test-one F=signing`
**Red-first:** `scripts/self-test.sh --only stations` — scripts/self-test.sh scripts/tests/stations.sh
**Risks:** the key path visible in the station environment (a public path only; the private half stays in the agent); a reassigned executor CLI signing with a vendor key (the role decides).
**Commit:** `Sign station commits with the station role's key`

---

## R-6 — Turn signing on here and route the contracts to `git-as`
**Why last:** enforcement flips only after every path can sign.

**Approach:**
1. In this repo, run `agentic-flow signing publish` from the operator file (decision 2's existing keys) and `signing mode required`. Commit `.agentic-flow-signers` and the policy line. The owner key is added only if the human supplies one.
2. `CLAUDE.md`, `AGENTS.md`, the reviewer contracts and their templates: when `signing=required`, commit with `scripts/git-as <role>`; otherwise the existing wrappers. Keep this word-neutral; contract ceilings are not raised.
3. `ADOPTION.md`: signing is optional; turning it on with `setup`; the shared operator file and how a second repo reuses it; `ssh-agent`; and the policy switch.
4. Add accepted risk `role-keys-one-machine` (decision 6 and the threat model).

**DoD:** `agentic-flow signing check <base> HEAD --signers-at HEAD` passes over the full range (decision 10). Doctor passes. `check-harness-sync.sh` passes.
**Verify:** `make test-one F=contracts` and `scripts/doctor.sh --check`
**Red-first:** none
**Risks:** flipping enforcement before this pass's earlier steps are verified as executor-signed (run the bootstrap check before committing the flip); treating lifecycle's READY on this PR as proof of enforcement, which it is not, because the base still reads `off`; root and template drift.
**Commit:** `Require role signatures here and commit through git-as`

---

# Close-out

Claude, on `role-signing`, after the last approval, committing with `scripts/git-as approver`:

1. `VERSION` bumped to the next minor after the current release (0.22.0 at 2026-12-02) and a `CHANGELOG.md` entry: signing is optional and off by default, the signers file, the shared operator file, `git-as`, `agentic-flow signing`, the setup section, the `signing=` policy key, the CI job, and migration notes for adopters.
2. Before the push, run `agentic-flow signing check <base> HEAD --signers-at HEAD` and put its output in the close-out commit body (decision 10).
3. `agentic-flow ship`. The CHANGELOG makes the delta non-bookkeeping, so the reviewer runs `agentic-flow final-approve` for the final head.
4. After the merge, on `main`: run `agentic-flow signing check <base> <merged PR head>` with the default `--signers-at`, which now reads `main`'s signers file and policy, and post the result as a comment on the tracking issue. Update `product-harness-factory-optimization.md`'s next-docs list. The next plan's close-out notes that it was the first one enforced from the base.

---

## Status / Implementation status
- **Evidence schema:** v2
- **Tracking issue:** pending
- **Approval:** pending
- **Implementation head:** source=pr-head
- **Implementation PR:** pending
- **Verification evidence:** source=final-approval-run
- **Review verdict:** source=close-out-attestation
- **Memory:** pending
- Close-out: finalize Status/Tracker, set TRIAGE to Done, move this document and update
  the index in the last repository commit. After human push, obtain CI and a structured
  reviewer approval on the `Tracking issue` for that exact PR head and run attempt.
  Verify this moved file with `--phase close-out`, close the tracker without another
  repository edit, then recheck with `--phase pre-merge` before human merge.
