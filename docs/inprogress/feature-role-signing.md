<!-- TRIAGE (first pass · 2026-11-15 · revised 2026-12-02) -->
> **Type:** Feature · **Status:** 🟦 Proposal
> **Assurance:** Strict
> Part 1 of the signing follow-up: every commit is signed by its role's key, and lifecycle checks that, so a step commit shows the executor's key made it. Revision 2 (2026-12-02, owner request) makes signing optional (`signing=off` by default and quiet). One operator file outside the repo maps roles to keys and is shared by every repo on the machine. `agentic-flow setup` turns signing on, reusing that file. The committed `.agentic-flow-signers` file and the `signing=` policy line stay. Revision 3 answered the first review: it added required roles and fixture-only key rules. Revision 4 answers the second review by subtraction (owner decision, 2026-12-02). The CI signature check is deferred, because binding a base-side result to the exact PR head needs plumbing out of proportion to a check for honest mistakes. Signing is a local check, not a trust boundary. The bootstrap PR is checked once against its own signers file, and the reviewer records the result in the final-head approval. Revision 5 answers the third review. Controller stations commit with plain `git commit` under signing config the launcher injects, including the agent socket for agent-held keys, and `git-as` is for interactive commits only. The bootstrap check runs after R-5's local commit. Every checked range is capped at 250 commits. Phase 2 (`0.16.0`) and the identity flip have merged, and Phase 4 is done, so the ordering gate is met. It still waits on the 1.0 brief and approval. Part 2 (role-neutral contracts and labels) is Phase 4's R-22. Draft for approval; nothing is executed.

# Feature — Role-signed commits

## Tracker
- [ ] r-1 — signers file, policy line, shared operator signing file and `git-as` — open
- [ ] r-2 — signing in `setup` and `doctor` — open
- [ ] r-3 — lifecycle checks each range's signer — open
- [ ] r-4 — controller stations sign as their role — open
- [ ] r-5 — turn signing on here and route the contracts — open

---

# Part A — Analysis

## Goal

Every commit in this repo is already signed: `git-claude`, `git-codex` and `git-opencode` each sign with their own SSH key. Nothing checks those signatures. GitHub shows them as Unverified (reason `no_user`), because the local signing address belongs to no GitHub account. Locally, `git log --format=%G?` errors because no allowed-signers file is configured. So a step commit made by the wrong wrapper, by hand, or unsigned would pass every gate.

This pass makes signatures evidence for adopters who want it. Each role has a published public key. Lifecycle checks that every commit in a step's range was signed by the executor key, and that plan and close-out commits were signed by the approver key. Controller stations sign as their role and are checked before their work is accepted. The key follows the role, not the vendor, so a Claude executor under Phase 2's `roles` still signs as the executor.

Signing is **optional**. An adopter who never turns it on sees no new file, warning or check. Turning it on is one `setup` answer. Private keys and the role-to-key map stay outside the repo, in one operator file that every repo on the machine reuses. A second repo does not ask for keys again.

## Current state

| What | State on 2026-12-02 | Where |
|---|---|---|
| Wrappers | `git-claude` (Claude, `claude_agent_key`), `git-codex` (Codex, `codex_agent_key`), `git-opencode` (opencode, `opencode_agent_key`). Each sets name, email and an SSH signing key. They live in the operator's `~/.local/bin` and are not in the repo. | operator machine; `~/.claude/CLAUDE.md` |
| Signatures | Present on the agent commits, and none can be verified, because no `gpg.ssh.allowedSignersFile` is configured. | `git log --format='%G? %an'` |
| Gates | Lifecycle checks ancestry (G-2), verdict authors and CI, but not who signed a commit. No CI job checks signatures. | `scripts/lifecycle-status.sh`, `.github/workflows/ci.yml` |
| Final-head approval | The reviewer's `agentic-flow final-approve <doc> [--body-file <path>]` posts a marker on the tracking issue naming the PR, head, run and attempt. | `scripts/lib/ship.sh` |
| Contracts | `CLAUDE.md` says commit with `git-claude`, and `AGENTS.md` with `git-codex`, so the vendor names the key. | root and template contracts |
| Stations | Controller stations commit with plain `git commit` inside `launch_station`'s environment, so they are unsigned unless that environment sets signing. | `scripts/lib/launch.sh` (`launch_station`, `launch_preflight`) |
| Setup | `agentic-flow setup` prompts for station CLIs, plan-tier keys and shipping permissions, writes through `roles set` and `config set`, and prints the commands it ran. | `scripts/lib/setup.sh` |

## Proposed approach

### Option A — role keys in an allowed-signers file, checked locally (recommended)
- A committed `.agentic-flow-signers` file in the `ssh-keygen` allowed-signers format maps role principals to **public** keys. It exists only once signing is turned on.
- `signing=required|off` in `.agentic-flow-review-policy` switches enforcement. Absent means off.
- One operator file outside the repo, `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`, says which local key signs for each role. Every repo on the machine reads the same file.
- `scripts/git-as <role>` signs with that key. Lifecycle checks the signer per range, and the controller checks each station's commits.
- `setup` turns it on: it reuses or fills the operator file, writes the signers file from it, and sets the policy line.
- No new trust root, nothing secret in the repo, and it works offline.

### Option B — have the GitHub Apps create commits through the API
GitHub signs those commits, and they show as Verified under the bot's name. It needs Contents write for the executor App, which reverses the rule that no agent token can push. It also moves commit creation off the local worktree. Rejected.

### Option C — GitHub's Verified badge only
Register the agent keys on the owner's account. The commits would then verify as the owner, which erases the roles. Rejected.

### Option D — Option A plus a trusted CI check (deferred)
A `pull_request_target` workflow would run the base's verifier over the PR head, so a PR could not change the code that judges it. Two review rounds showed what that needs: the result has to be bound to the exact PR number, base and head, which means a commit status posted from the base-side run. Lifecycle would then verify that status's run provenance. A hosted GitHub test would have to prove an older head's result cannot satisfy close-out. That is a trust boundary against hostile PRs. This pass's value is catching honest mistakes, which the local check already does. Deferred to a follow-up, with the constraints recorded under *Out of scope*.

**Recommendation:** Option A.

### Decisions this brief makes (veto at approval)

1. **Ordering is met.** Stations commit inside `launch_station`'s environment (Phase 2, merged at `0.16.0`), and R-4 extends it.
2. **Keys follow roles.** The principals are `executor`, `reviewer`, `approver` (planner and closer) and, optionally, `owner` (the human). On this machine, executor = `codex_agent_key`, approver = `claude_agent_key` and reviewer = `opencode_agent_key`, so every existing wrapper keeps producing valid signatures and no new key is needed.
3. **Commits are attributed to the role's App.** `git-as` sets author and committer to the name and email in the operator file. For this repo those are the role App's bot name and noreply address, so GitHub links each commit to the same bot that posted its handoff. The badge stays Unverified, because GitHub cannot hold a key for a bot. That is cosmetic; the harness check is what counts.
4. **Optional and quiet when off.** `signing=off` is the default for adopters and for an absent line, and it is the **only** condition that skips a signature check. When off, doctor prints one informational line, lifecycle prints "signatures: not enforced", and `git-as` still works but is not required. No warning asks the adopter to turn it on. Under `signing=required`, a missing or invalid signers file is a failure, never a skip. This repo turns it on in R-5.
5. **One operator file, shared across repos.** The role-to-key map is per machine, not per repo: `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`. Private keys stay where they are (`~/.ssh` or `ssh-agent`), and the file names only public-key paths. A second repo's `setup` finds the file, shows the roles it already covers and reuses them. The signers file is generated from it, so the public keys are the same in every repo. To share the file across machines, the operator syncs or symlinks it; the harness does not.
6. **Keys must sign without a prompt.** Unattended stations cannot answer a passphrase prompt, so each role key is either in `ssh-agent` or has no passphrase. That is recorded as an accepted risk in R-5. Separately, as with the App keys, any process running as the operator can sign as any role. For an agent-held key, the station also receives `SSH_AUTH_SOCK` (decision 11), so it can ask the agent to sign with any key the agent holds, including another role's. The controller's claimed-head check still rejects a station commit signed by the wrong principal. The accepted risk names this, and `ADOPTION.md` notes that a passphrase-less file key per role avoids passing the socket.
7. **Setup does not generate keys.** It lists the `~/.ssh/*.pub` files it finds and accepts a path. If none fits, it prints the `ssh-keygen -t ed25519` command and leaves the role unset. Generating keys would add passphrase and overwrite handling for a one-time step.
8. **Required roles are executor and approver.** They are the roles that commit in a plan. `signing=required` needs both: in the signers file (`make check`), in setup before it writes the policy line, and in doctor on any machine that runs the harness for the repo. `reviewer` and `owner` are optional. When present, they are validated the same way. A required role that later fails its probe on an enabled repo fails doctor, `git-as` and the executor station preflight, naming the role. Nothing turns the policy off automatically; that stays a human decision through `setup` or `signing mode off`.
9. **A local check, not a trust boundary.** Lifecycle and the controller run the plan branch's own scripts, so a hostile branch could change the verifier. This pass does not defend against that. It catches honest mistakes and makes the signer visible. The trusted CI check is Option D's follow-up.
10. **Bootstrap is checked once, in the final-head approval.** The PR that turns signing on reads `signing=off` from its own merge base, so lifecycle does not enforce it. Before posting final-head approval, the reviewer runs `agentic-flow signing check <base> <final head> --signers-at <final head>`. That checks every non-merge commit in the PR against the signers file the PR proposes. The reviewer passes the output in `final-approve --body-file`, whose marker already names the PR, head, run and attempt, so the record sits outside the repo and is tied to the exact final SHA. This proves every commit was signed by a known role key. It does not prove per-range roles: those are first enforced by lifecycle on the next plan, whose close-out says so. There is no post-merge rerun. Because `--signers-at` reads a committed tree, the executor's run in R-5 comes after R-5's local commit and before its handoff. The reviewer repeats it against the final close-out SHA.
11. **Stations use plain `git commit`; `git-as` is for interactive commits.** The launcher runs each station under `env -i` with a fixed environment, so a station has no `XDG_CONFIG_HOME`, no operator file lookup and, today, no `SSH_AUTH_SOCK`. Under `signing=required`, the controller resolves the station role's key from the operator file before launch and injects git's signing settings through the `GIT_CONFIG_COUNT` entries `launch_environment` already builds. The station commits with plain `git commit`. When the role key is agent-held, `SSH_AUTH_SOCK` is added to the station's environment, and only then. The preflight signing probe runs inside that same `env -i` environment, not in the parent shell, so a probe that passes means the station can sign. `git-as` stays the interactive path, where the operator's shell has the operator file and agent.
12. **Every checked range is capped at 250 commits.** That matches GitHub's PR commit page and is far above any plan here. `signing check` and lifecycle count the range's commits with `git rev-list --count` before verifying any of them. Above the cap, `signing check` exits 4 and lifecycle is BLOCKED, each naming the count and the cap. Nothing is verified partially.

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
    signing=required, it must exist and hold at least one executor and one approver
    key (decision 8)
  real public keys are allowed here and only here; fixtures generate theirs at run time

.agentic-flow-review-policy
  signing=required|off                  new; absent = off
  read from the merge base by lifecycle, so a branch cannot turn its own check off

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
                                         inputs: the commit range is
                                           (merge-base(<base>, <head>), <head>]; the
                                           signers file is read at <rev>, default that
                                           merge base. Passes when every non-merge
                                           commit in the range is signed by a principal
                                           in that file; any role is accepted, because
                                           per-range roles are lifecycle's job. Reads
                                           no policy line. Used for the bootstrap PR
                                           (decision 10). Refuses a range of more than
                                           250 commits before verifying any (decision 12)
  exit 0 ok · 1 a commit failed · 2 usage or invalid value · 4 range over the cap ·
    5 I/O · 6 no operator row for a required role ·
    7 signers file missing or invalid at <rev>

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
  fails if the signers file is missing, invalid or lacks an executor or approver key,
    if this machine's operator file has no row for either, or if either row's key is
    not in the signers file under its role or cannot sign without a prompt; optional
    roles with a row are checked the same way; nothing changes the policy
doctor, when signing=off: one informational line

scripts/git-as <role> <git args…>              interactive commits only (decision 11)
  git with user.name, user.email, gpg.format=ssh, commit.gpgsign=true and
    user.signingkey set from the operator row for <role>: the private-key path when
    the private half sits next to the public key and the agent does not hold it,
    otherwise the public-key path, which ssh-keygen resolves through the agent
  on `commit`, verifies that the new commit's signer principal is <role>@agentic-flow
    against .agentic-flow-signers, and exits 1 naming the mismatch if not (the commit
    stays, unpushed, for the human to amend)
  no operator row for <role> → exit 6 naming the file; never commits unsigned
  keeps the Co-Authored-By trailer behavior of today's wrappers

scripts/lib/signing.sh
  signing_principal <commit> <signers-rev>   → <role> | unsigned | unknown | bad
    git verify-commit against .agentic-flow-signers as it stands at <signers-rev>,
    then `ssh-keygen -Y find-principals` for the principal
  signing_check_range <base> <head> <role|any> <signers-rev>
                                              → ok | over-cap | the first failing commit
                                                and why; counts the range first and
                                                verifies nothing above 250 (decision 12)

lifecycle-status.sh (R-3)
  reads signing= and .agentic-flow-signers at the merge base, never at the commit
    under review, so a branch cannot add its own key or turn the check off
  signing=off → one line "signatures: not enforced"; nothing else changes
  signing=required and the signers file missing or invalid → BLOCKED, naming the file
  signing=required, coverage ranges as G-2 and close-out attestation already define them:
    plan-approval range        → approver
    step k (prev head, head]   → executor
    close-out delta            → approver or owner
  any commit outside its range's role → BLOCKED "commit <sha12> signed by <principal>,
    expected <role>"; merges in the range keep today's NEEDS-REVIEW
  a range over 250 commits → BLOCKED naming the count and the cap (decision 12)

Station launch environment (R-4, decision 11)
  the controller reads the operator file in its own environment, before launch; the
    station never reads it and never runs git-as
  when signing=required: launch_environment's GIT_CONFIG_COUNT entries add
    gpg.format=ssh, commit.gpgsign=true, user.signingkey (resolved as for git-as),
    user.name and user.email for the station's role
  when that key is agent-held: LAUNCH_ENV also gets SSH_AUTH_SOCK, and nothing else
    from the agent's environment
  the station commits with plain `git commit`
  launch_preflight's signing probe runs under `env -i "${LAUNCH_ENV[@]}"`, the same
    environment the station gets; it fails the executor station, naming the role, when
    there is no operator row or the probe cannot sign
  the controller's claimed-head checks add: every commit in base_head..head is
    signed by the station's role principal; otherwise the bad-claimed-head andon
  the reviewer station never commits, so it needs no key in its environment
  signing=off → the environment and checks are unchanged
```

## Threat model (one paragraph)

The signers file holds public keys only. The private keys stay in the operator's `~/.ssh` or `ssh-agent`, and the operator signing file outside the repo names only their public halves. Lifecycle reads the signers file and the `signing=` line from the merge base, so a branch cannot add its own key or turn the check off and still pass. A change to either lands only on the base branch, after review. This is a local check, not a trust boundary (decision 9). Lifecycle and the controller run the plan branch's own scripts, so a hostile branch could change the verifier; the trusted CI check that would stop that is deferred (Option D). Sharing one operator file across repos shares no secret: each repo still gets only the public keys it publishes. A key compromised in one repo is compromised in all of them, as it already is with today's global wrappers. What a valid signature proves: the commit was made with that role's key on a machine holding it. What it does not prove: which model wrote the content, or that the operator's other processes did not use the key. Every role key sits on one machine, like the App keys (Phase 1's threat model, unchanged). The value is catching honest mistakes, such as a hand-made commit in a step range, the wrong wrapper, an unsigned station commit, or a rebased commit signed by someone else. Passphrase-less or agent-held keys are needed for unattended runs (decision 6).

## Failure behavior

| External call | On timeout | On malformed response | On partial success |
|---|---|---|---|
| `git verify-commit` / `ssh-keygen -Y` | n/a (local) | malformed signature → `bad`, BLOCKED | n/a |
| signers file at the merge base under `signing=required` | n/a | missing or invalid → lifecycle BLOCKED and doctor fails, both naming the file; never a skip (decision 4) | n/a |
| signers file at `--signers-at` for `signing check` | n/a | missing or invalid → exit 7 naming the file and revision | n/a |
| operator signing file missing or unreadable | n/a | malformed row → exit 2 with `file:line`; `git-as` and a required station preflight fail, naming the file | n/a |
| `git-as` signing (`ssh-keygen -Y sign` through git) | agent not reachable → git fails; `git-as` exits 1, no commit | n/a | committed but signer mismatch → exit 1 naming it; nothing pushed |
| setup's dry signing probe | time-boxed; reports "needs agent" for that role | n/a | the policy line is written only after executor and approver both probe clean |
| a required role's probe fails on an already-enabled repo | time-boxed | n/a | doctor, `git-as` and the executor station preflight fail naming the role; the policy is not changed |
| station `git commit` cannot reach the agent | git fails inside the station; the station reports failure | n/a | no commit → no claimed head; preflight's in-environment probe makes this a launch failure in the normal case |
| checked range over 250 commits | n/a | n/a | `signing check` exits 4, lifecycle BLOCKED, both naming the count; nothing verified |

Bounds: at most 250 commits per checked range (decision 12), so at most 250 `verify-commit` calls per range. The operator file is ≤ 64 KiB and ≤ 256 lines, like the config files.

## Out of scope / What NOT to build in this pass

- **A CI signature check (Option D).** Deferred; plan it only if adopters need a boundary against hostile PRs. Constraints from two review rounds:
  - Run the base's workflow and verifier through `pull_request_target`. Read the PR head as Git objects only, never check it out or run its code, and use no secrets.
  - Take the range from the PR event's own base and head SHAs, not from `main`.
  - Bind the result to the exact PR number, base SHA and head SHA. A `pull_request_target` run is not attached to the PR head, and lifecycle's run lookup filters by `head_sha`. That means a commit status posted from the base-side run, plus a lifecycle check of that status's run provenance.
  - Cover it with a hosted GitHub test proving that an older head's result cannot satisfy close-out.
  - Skip only under `signing=off`, and fail on a missing or invalid signers file under `signing=required`.
- Role-neutral contracts, role-named labels and a non-Claude planner: Phase 4's R-22.
- GitHub's Verified badge for agent commits (Options B and C).
- Generating keys in `setup` (decision 7) and syncing the operator file across machines.
- Per-repo name or email overrides on top of the shared operator file.
- Signing tags or releases.
- Re-signing or re-checking history before this pass: checks cover each pass's own range only.
- A post-merge rerun of the bootstrap check (decision 10).
- Removing the operator's global wrappers: they keep working in other projects. In a repo with `signing=required`, contracts route to `git-as`.

## Open questions

- Does `git verify-commit` report the principal the same way across git 2.34 to 2.55 and OpenSSH 8.x to 10.x? R-3 pins the behavior with fixtures generated at test time, using `ssh-keygen` from the runner's own toolchain.
- Should `owner` signatures be accepted inside a step range for a human hand-fix? The brief says no: a human fix in a step range is an executor job or a re-plan. Say so at approval if you disagree.

---

# Part B — Implementation Brief

> **Audience:** the implementing agent (Codex). Foundations first, then setup, then the gate, then the station, then enforcement. One logical commit per step; stage files by name; why-first commit bodies.

```agentic-flow-plan
id: role-signing
profile: strict
tracking: Plan: Role-signed commits
branch: role-signing
steps: r-1 r-2 r-3 r-4 r-5
```

## Prerequisite
Phase 2 (`feature-line-controller.md`, tracker #138), the identity flip (tracker #146) and the setup wizard (`feature-setup-upgrade-wizard.md`) are merged. Otherwise stop and tell the human.

## Branch
Base: `main`. One branch and one PR: `role-signing`. Each step is one commit with `Fixes #N`. Review fixes land as new commits; never amend after a handoff.

## Invariants
- Bash 3.2; payload membership in `config/payload.tsv` only. `.agentic-flow-signers` is project-owned and never a payload destination.
- No key material in any committed fixture or test: tests generate throwaway keys with `ssh-keygen` at run time (see `CLAUDE.md` Gotchas on credential-shaped strings). No committed file contains a private key. Real public keys are allowed only in this repo's `.agentic-flow-signers`, which `make check` validates.
- Lifecycle reads the signers file and the `signing=` line from the merge base, never from the commit under review. Only `signing check --signers-at` reads another revision, and it reads no policy.
- `signing=off` is the only skip. Under `signing=required`, a missing or invalid signers file fails.
- Tests point `XDG_CONFIG_HOME` at a temporary directory and never read or write the operator's real signing file. Tests that start an `ssh-agent` kill it on exit and never use the operator's agent.
- Controller stations never read the operator file and never run `git-as`. The only addition to the station's `env -i` environment beyond git config entries is `SSH_AUTH_SOCK`, and only for an agent-held role key.
- With `signing=off` or no signers file, every existing test passes unchanged.
- No workflow file changes in this pass.
- Hermetic tests; no network in `make test`.

## Definition of done (whole brief)
- Every step's DoD is met. `make check`, `make test`, `make build` and `scripts/doctor.sh --check` are green here and in a fresh export.
- All fourteen acceptance scenarios below pass as tests.
- Bootstrap (decision 10): the reviewer's final-head approval for this PR carries a passing `agentic-flow signing check <base> <final head> --signers-at <final head>`.

## Acceptance scenarios (written at Spec; the executor does not edit these)
1. **Role per range.** In a fixture plan, every step commit signed by the executor key gives READY. One step commit signed by the approver key gives BLOCKED, naming the commit, `approver` and the expected `executor`.
2. **Unsigned and unknown.** An unsigned commit in a step range is BLOCKED "unsigned". A commit signed by a key missing from the signers file is BLOCKED "unknown signer".
3. **Branch cannot add its own key or turn the check off.** A branch adds a new key under `executor` to `.agentic-flow-signers` and signs a step commit with it. Another branch sets `signing=off` and adds an unsigned step commit. Lifecycle rejects both, because it reads the signers file and the policy from the merge base.
4. **Close-out delta.** Close-out commits signed by the approver or the owner pass. One signed by the executor is BLOCKED.
5. **Off by default and quiet.** In a fresh export with no `signing=` line and no signers file, lifecycle prints "signatures: not enforced", doctor prints one informational line and no warning, and nothing else changes.
6. **`git-as`.** `git-as executor commit` produces a commit signed by the executor principal, with the configured name and email and the trailer. With no operator row it exits 6 and creates no commit. With a key that the signers file lists under another role, it exits 1 naming the mismatch.
7. **Required with a bad signers file.** With `signing=required` at the merge base, a fixture with the signers file deleted and one with an unparseable line each give lifecycle BLOCKED and a failing doctor, both naming the file. Neither case is reported as skipped or "not enforced".
8. **Station signs as its role, through the real launch path.** Under the controller, with a fake executor station on claude and `signing=required`, run through `launch_station`'s actual `env -i` environment with a custom `XDG_CONFIG_HOME` set only in the controller's shell:
   - With an agent-held key (a throwaway key added to a test `ssh-agent`, its private file removed), the station's plain `git commit` is signed by the executor principal. With the same setup but `SSH_AUTH_SOCK` withheld, the preflight probe fails before launch, naming `executor`.
   - With a passphrase-less file key, the commit is signed and `SSH_AUTH_SOCK` is absent from the station's environment.
   - The station's environment holds no `XDG_CONFIG_HOME` and the station never reads the operator file.
   - A station commit signed by any other principal raises the bad-claimed-head andon, and no submit is posted.
9. **Signers file validation.** `make check` fails on an unknown principal, a missing `namespaces="git"`, a key listed under two roles, or private-key material in the file.
10. **Shared across repos.** Two fixture repos share one `XDG_CONFIG_HOME`. `setup` in the first fills the operator file and turns signing on. `setup` in the second asks no key question, marks each role "shared", and writes a signers file with the same public keys. Neither repo's tree contains the operator file or any private key.
11. **Setup on and off.** `setup` answering `required` runs `signing role`, `signing publish` and `signing mode required`, and prints them. A required role whose key fails the dry probe leaves the policy at `off` and names the role. Answering `off` runs only `signing mode off` and keeps both files.
12. **Missing required role.** Setup with operator rows for executor and reviewer only (no approver) does not write `signing=required` and names `approver`. In a repo already at `signing=required`, removing the approver row, or making its key fail the probe, fails doctor and `git-as approver`, each naming `approver`, and the policy line is unchanged. `signing mode required` and `make check` refuse a signers file with no approver key.
13. **Bootstrap check.** In a fixture where the base has no signers file and `signing=off`, and the head adds both with `signing=required`, `signing check <base> <head> --signers-at <head>` passes when every non-merge commit is signed by a listed key. It exits 1 naming an unsigned commit, and exits 7 when `--signers-at` names a revision without the file. With the default `--signers-at` (the merge base) it exits 7.
14. **Range cap.** A fixture range of 251 non-merge commits makes `signing check` exit 4 and lifecycle BLOCKED, each naming 251 and the cap of 250, and no `verify-commit` runs. A range of exactly 250 is checked normally.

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
1. `.agentic-flow-signers` format and validation in `make check`, per the Interface: when present, and required under `signing=required`.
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
3. Doctor: under `off`, one informational line. Under `required`, the checks in the Interface: the signers file present and valid with both required roles, this machine's operator rows for them, each key under its role, and a clean probe. Optional roles with a row are checked the same way. Doctor never changes the policy.

**DoD:** scenarios 10, 11 and 12 pass, along with the doctor halves of scenarios 5 and 7. Existing setup tests pass unchanged when the signing answer is the default.
**Verify:** `make test-one F=signing` and `scripts/doctor.sh --check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** a passphrase prompt hanging setup or doctor (time-box and report "needs agent"); writing `signing=required` before every needed role probes clean; setup's non-terminal path printing stale command forms.
**Commit:** `Turn role signing on from setup and report it in doctor`

---

## R-3 — Check each range's signer in lifecycle
**Why third:** it is the gate that gives the signatures meaning.

**Approach:**
1. `signing_principal` and `signing_check_range` in `scripts/lib/signing.sh` per the Interface, with the signers revision as an explicit input. `agentic-flow signing check` wraps `signing_check_range` with role `any`.
2. Lifecycle reads the policy and the signers file at the merge base. It applies the check to the ranges G-2 and close-out attestation already compute: plan approval → approver, steps → executor, close-out delta → approver or owner. No new range logic.
3. With `signing=off`, one informational line and no change in verdicts. Under `signing=required`, a missing or invalid signers file is BLOCKED.

**DoD:** scenarios 1–4, 13 and 14 pass, along with the lifecycle halves of scenarios 5 and 7. Every existing lifecycle fixture passes unchanged under `signing=off`.
**Verify:** `make test-one F=signing` and `make test-one F=lifecycle`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** reading the signers file or policy from HEAD (scenario 3); treating a missing signers file as "not enforced" under `required` (scenario 7); git-version differences in `%GS` (pin with generated fixtures); a merge commit in the range (keep today's NEEDS-REVIEW).
**Commit:** `Check that each lifecycle range was signed by its role`

---

## R-4 — Sign controller station commits as the station's role
**Why fourth:** it extends the station launch environment, and the gate that checks it exists by now.

**Approach:**
1. Under `signing=required`, the controller resolves the station role's key from the operator file before launch, keyed by station role, never by CLI. `launch_environment` adds the git signing entries to its `GIT_CONFIG_COUNT` list, plus `SSH_AUTH_SOCK` only for an agent-held key (decision 11).
2. `launch_preflight` runs the signing probe under `env -i "${LAUNCH_ENV[@]}"`, and fails an executor station whose role has no operator row or cannot sign there.
3. The station packet tells the executor to commit with plain `git commit`.
4. Add the signer check to the controller's claimed-head checks.
5. Under `signing=off`, nothing changes.

**DoD:** scenario 8 passes, including its agent-held and file-key cases through the actual launch path. The station scenarios still pass with signing off and with signing configured.
**Verify:** `make test-one F=stations` and `make test-one F=signing`
**Red-first:** `scripts/self-test.sh --only stations` — scripts/self-test.sh scripts/tests/stations.sh
**Risks:** probing in the parent shell instead of the station environment (scenario 8's withheld-socket case); passing more of the parent environment than `SSH_AUTH_SOCK`; a station wrapper such as `git-codex` overriding the injected key (the packet says plain `git commit`, and the claimed-head check catches the rest); a test leaking its `ssh-agent`.
**Commit:** `Sign station commits with the station role's key`

---

## R-5 — Turn signing on here and route the contracts to `git-as`
**Why last:** enforcement flips only after every path can sign.

**Approach:**
1. In this repo, run `agentic-flow signing publish` from the operator file (decision 2's existing keys) and `signing mode required`. Commit `.agentic-flow-signers` and the policy line. The owner key is added only if the human supplies one.
2. `CLAUDE.md`, `AGENTS.md`, the reviewer contracts and their templates: when `signing=required`, interactive commits use `scripts/git-as <role>`, and controller stations use plain `git commit` with the injected signing config (decision 11). Otherwise the existing wrappers. The reviewer contract adds the bootstrap rule: for a PR that adds `.agentic-flow-signers`, run `signing check <base> <head> --signers-at <head>` before `final-approve` and pass its output in `--body-file`. Keep this word-neutral; contract ceilings are not raised.
3. `ADOPTION.md`: signing is optional; turning it on with `setup`; the shared operator file and how a second repo reuses it; `ssh-agent`; the policy switch; and that this is a local check, not a CI boundary.
4. Add accepted risk `role-keys-one-machine` (decisions 6 and 9 and the threat model), including the agent socket a station receives for an agent-held key.

**DoD:** after R-5's local commit and before its handoff, `agentic-flow signing check <base> HEAD --signers-at HEAD` passes over this branch. `--signers-at` reads a committed tree, so it exits 7 before that commit (decision 10). Doctor passes. `check-harness-sync.sh` passes.
**Verify:** `make test-one F=contracts` and `scripts/doctor.sh --check`, then, after the local commit, `scripts/agentic-flow signing check main HEAD --signers-at HEAD`
**Red-first:** none
**Risks:** handing off with a failing bootstrap check (if it fails, fix with new commits before handoff; never amend); treating lifecycle's READY on this PR as proof of enforcement, which it is not, because the base still reads `off`; root and template drift.
**Commit:** `Require role signatures here and commit through git-as`

---

# Close-out

Claude, on `role-signing`, after the last approval, committing with `scripts/git-as approver`:

1. `VERSION` bumped to the next minor after the current release (0.22.0 at 2026-12-02) and a `CHANGELOG.md` entry: signing is optional and off by default, the signers file, the shared operator file, `git-as`, `agentic-flow signing`, the setup section, the `signing=` policy key, that the check is local and not a CI boundary, and migration notes for adopters.
2. `agentic-flow ship`. The CHANGELOG makes the delta non-bookkeeping, so the reviewer runs `agentic-flow final-approve` for the final head. Per decision 10, the reviewer first runs `signing check <base> <final head> --signers-at <final head>` and passes its output in `--body-file`.
3. After the merge, on `main`: update `product-harness-factory-optimization.md`'s next-docs list. The next plan's close-out notes that it was the first one enforced from the base.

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
