<!-- TRIAGE (first pass · 2026-11-15 · revised 2026-12-08) -->
> **Type:** Feature · **Status:** 🟦 Proposal
> **Assurance:** Strict
> Part 1 of the signing follow-up: every commit is signed by its role's key, and lifecycle checks that, so a step commit shows the executor's key made it. Signing is optional (`signing=off` by default and quiet). One operator file outside the repo maps roles to keys and is shared by every repo on the machine. `agentic-flow setup` turns signing on, reusing that file. The committed `.agentic-flow-signers` file holds public keys only. Every commit goes through `scripts/git-as`, which keeps the wrappers' restrictions. It is a local check for honest mistakes, not a trust boundary: the trusted CI check is deferred. Revisions 2–8 (2026-12-02 and 2026-12-03) answered the owner's optional-signing request and six review rounds. Revision 9 (2026-12-03, owner-approved over-engineering pass) cuts four parts:
> - the `signing check` command (revision 10, answering the seventh review: the PR that turns signing on is accepted unverified, because the one-liner that replaced the command needs `git -c`, which the policy denies);
> - `git-as`'s own post-commit verification;
> - `doctor --stations --signing` and its temporary signers file;
> - the unused `reviewer` principal.
>
> Revision 11 (2026-12-08) answers the eighth review, with two owner decisions:
> - `ship`'s close-out commit goes through `git-as approver`;
> - key rotation during a plan is a documented procedure, with no new check;
> - doctor's signing checks are split by scope, so repo-only CI keeps passing;
> - the Prerequisite names the 1.0 gate.
>
> Revision 12 (2026-12-08) answers the ninth review. Revision 11's rotation procedure merged the base into in-flight plans, which close-out attestation rejects. Rotation now publishes the new key first and switches to it after in-flight plans close. A plan whose key is gone is restarted.
>
> Revision 13 (2026-12-08) answers the tenth review. When a key is lost before its replacement is published, the replacement reaches the base through the methodology's emergency hotfix path, and affected plans restart after that.
>
> Revision 14 (2026-12-08, owner decision) lifts the 1.0 ordering gate. This plan runs before the 1.0 brief, and the Prerequisite no longer names it.
>
> Phase 2 (`0.16.0`) and the identity flip have merged, and Phase 4 is done, so the station ordering gate is met. The plan no longer waits on the 1.0 brief. Part 2 (role-neutral contracts and labels) is Phase 4's R-22. Nothing is executed yet.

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

This pass makes signatures evidence for adopters who want it. Each committing role has a published public key. Lifecycle checks that every commit in a step's range was signed by the executor key, and that plan and close-out commits were signed by the approver key. Controller stations sign as their role and are checked before their work is accepted. The key follows the role, not the vendor, so a Claude executor under Phase 2's `roles` still signs as the executor.

Signing is **optional**. An adopter who never turns it on sees no new file, warning or check. Turning it on is one `setup` answer. Private keys and the role-to-key map stay outside the repo, in one operator file that every repo on the machine reuses. A second repo does not ask for keys again.

## Current state

| What | State on 2026-12-02 | Where |
|---|---|---|
| Wrappers | `git-claude` (Claude, `claude_agent_key`), `git-codex` (Codex, `codex_agent_key`), `git-opencode` (opencode, `opencode_agent_key`). Each sets name, email and an SSH signing key. They live in the operator's `~/.local/bin` and are not in the repo. | operator machine; `~/.claude/CLAUDE.md` |
| Signatures | Present on the agent commits, and none can be verified, because no `gpg.ssh.allowedSignersFile` is configured. | `git log --format='%G? %an'` |
| Gates | Lifecycle checks ancestry (G-2), verdict authors and CI, but not who signed a commit. No CI job checks signatures. | `scripts/lifecycle-status.sh`, `.github/workflows/ci.yml` |
| Final-head approval | The reviewer's `agentic-flow final-approve <doc> [--body-file <path>]` posts a marker on the tracking issue naming the PR, head, run and attempt. | `scripts/lib/ship.sh` |
| Contracts | `CLAUDE.md` says commit with `git-claude`, and `AGENTS.md` with `git-codex`, so the vendor names the key. | root and template contracts |
| Stations | Controller stations run under `env -i` with a fixed environment (no `SSH_AUTH_SOCK`, no `XDG_CONFIG_HOME`). They commit through the vendor wrappers, because the command policy denies bare `git commit` ("use the role signing wrapper so bare Git cannot skip scanning"). | `scripts/lib/launch.sh` (`launch_environment`, `launch_preflight`) |
| Command policy | Denies bare `git commit`, `git -c`, and `commit -n`/`--no-verify` everywhere. For each wrapper it also denies `push`, broad `add` forms, and `-n`/`--no-verify` including later-flag forms. Rendered into native rules for Claude, Codex and OpenCode. The station probe checks the deny list through the real CLI and makes a real station commit (`commit_paths`), today with hooks off and `commit.gpgsign=false`. | `config/command-policy.tsv`, `config/stations/command-policy-probes.txt`, `scripts/lib/probe.sh` |
| Close-out commit | With no PR yet, `ship` prepares the close-out and commits it with `AGENTIC_CLOSER_COMMIT`, which defaults to `git-claude`. It calls `<closer> commit -m … -m … -- <paths>`, then checks that the new commit's tree equals the prepared index. With an empty setting it stages the close-out and stops. | `scripts/lib/ship.sh` (`ship_run`, `ship_commit_close_out`) |
| Doctor scopes | `--scope repo` checks portable repository invariants and is what CI runs, on a runner with no operator files. `--scope env` checks workstation tooling. `all` is the default. | `scripts/doctor.sh`, `.github/workflows/ci.yml` |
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
A `pull_request_target` workflow would run the base's verifier over the PR head, so a PR could not change the code that judges it. Two review rounds showed what that needs:
- The result has to be bound to the exact PR number, base and head, which means a commit status posted from the base-side run.
- Lifecycle would then verify that status's run provenance.
- A hosted GitHub test would have to prove an older head's result cannot satisfy close-out.

That is a trust boundary against hostile PRs. This pass's value is catching honest mistakes, which the local check already does. Deferred to a follow-up, with the constraints recorded under *Out of scope*.

**Recommendation:** Option A.

### Decisions this brief makes (veto at approval)

1. **Ordering is met.** Stations commit inside `launch_station`'s environment (Phase 2, merged at `0.16.0`), and R-4 extends it. On 2026-11-21 the owner had ordered this plan after the 1.0 brief that takes R-14b and R-22. The owner lifted that on 2026-12-08, so this plan runs first, and that brief starts from contracts that already route to `git-as`.
2. **Keys follow committing roles.** The principals are `executor`, `approver` (planner and closer) and, optionally, `owner` (the human). The reviewer never commits, so it has no principal. On this machine, executor = `codex_agent_key` and approver = `claude_agent_key`, so the existing wrappers keep producing valid signatures and no new key is needed.
3. **Commits are attributed to the role's App.** `git-as` sets author and committer to the name and email in the operator file. For this repo those are the role App's bot name and noreply address, so GitHub links each commit to the same bot that posted its handoff. The badge stays Unverified, because GitHub cannot hold a key for a bot. That is cosmetic; the harness check is what counts.
4. **Optional and quiet when off.** `signing=off` is the default for adopters and for an absent line, and it is the **only** condition that skips a signature check. When off, doctor prints one informational line, lifecycle prints "signatures: not enforced", and `git-as` still works but is not required. No warning asks the adopter to turn it on. Under `signing=required`, a missing or invalid signers file is a failure, never a skip. This repo turns it on in R-5.
5. **One operator file, shared across repos.** The role-to-key map is per machine, not per repo: `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`. Private keys stay where they are (`~/.ssh` or `ssh-agent`), and the file names only public-key paths. A second repo's `setup` finds the file, shows the roles it already covers and reuses them. The signers file is generated from it, so the public keys are the same in every repo. To share the file across machines, the operator syncs or symlinks it; the harness does not.
6. **Keys must sign without a prompt.** Unattended stations cannot answer a passphrase prompt, so each role key is either in `ssh-agent` or has no passphrase. That is recorded as an accepted risk in R-5. Separately, as with the App keys, any process running as the operator can sign as any role. For an agent-held key, the station also receives `SSH_AUTH_SOCK` (decision 11), so it can ask the agent to sign with any key the agent holds, including another role's. The controller's claimed-head check still rejects a station commit signed by the wrong principal. The accepted risk names this, and `ADOPTION.md` notes that a passphrase-less file key per role avoids passing the socket.
7. **Setup does not generate keys.** It lists the `~/.ssh/*.pub` files it finds and accepts a path. If none fits, it prints the `ssh-keygen -t ed25519` command and leaves the role unset. Generating keys would add passphrase and overwrite handling for a one-time step.
8. **Required roles are executor and approver.** They are the roles that commit in a plan. `signing=required` needs both: in the signers file (`make check`), in setup before it writes the policy line, and in doctor's workstation scope on any machine that runs the harness for the repo. Doctor's `repo` scope, which CI runs, checks only the committed policy and signers file. `owner` is optional. When present, it is validated the same way. A required role that later fails its probe on an enabled repo fails doctor, `git-as` and the executor station preflight, naming the role. Nothing turns the policy off automatically; that stays a human decision through `setup` or `signing mode off`.
9. **A local check, not a trust boundary.** Lifecycle and the controller run the plan branch's own scripts, so a hostile branch could change the verifier. This pass does not defend against that. It catches honest mistakes and makes the signer visible. The trusted CI check is Option D's follow-up.
10. **The bootstrap PR is accepted unverified (owner decision, 2026-12-03).** The PR that turns signing on reads `signing=off` from its own merge base, so lifecycle does not enforce it. Checking it would need either a harness command built for one PR, or Git config passed on the command line. The command policy denies the latter (`git -c`, `env`), and passing it through `GIT_CONFIG_*` variables would get around that deny. So it is reviewed as usual and its signatures are not checked. The next plan is the first one enforced from the base, and its close-out says so. The accepted risk in R-5 records this.
11. **One commit path, `scripts/git-as`, for stations and interactive sessions.** Bare `git commit` stays denied, because the wrapper is what keeps pre-commit scanning from being skipped. The launcher runs each station under `env -i`, so a station has no `XDG_CONFIG_HOME`, no operator file and, today, no `SSH_AUTH_SOCK`. Under `signing=required`, the controller resolves the station role's key from the operator file before launch. It injects git's signing settings through the `GIT_CONFIG_COUNT` entries `launch_environment` already builds, plus `AGENTIC_SIGNING_ROLE=<role>`. When the role key is agent-held, it also passes `SSH_AUTH_SOCK`, and only then. With `AGENTIC_SIGNING_ROLE` set, `git-as` reads no operator file, uses the injected config, and refuses any other role. Without it (an interactive session), `git-as` reads the operator file. The preflight signing probe runs inside the station's own `env -i` environment, not in the parent shell.
12. **Lifecycle caps each checked range at 250 commits, and reading stops at 251.** Lifecycle ranges have no other bound, and 250 matches GitHub's PR commit page and is far above any plan here. Lifecycle lists at most 251 commits of the range (`git rev-list --max-count=251`) before verifying any of them. If 251 come back, it is BLOCKED "more than 250 commits". No exact total is computed, and nothing is verified partially.
13. **`git-as` has the wrappers' restrictions, enforced twice.** The script itself accepts only `add` and `commit`, each with an allowlist rather than a denylist. Anything not listed is refused with exit 2, naming the argument, before git runs.
    - **`add` takes literal file paths only.** An optional leading `--`, then one or more paths, and no options: any argument before `--` that begins with `-` is refused. Each path, relative to the current directory, must stay inside the worktree. It must be either an existing regular file or symlink, or a file tracked in the index and missing from the working tree, which stages the deletion. Directories, untracked missing paths and paths outside the worktree are refused. `git-as` runs `git add -- <paths>` with `GIT_LITERAL_PATHSPECS=1`, so `*`, `?`, `[`, `:/` and `:(glob)` are literal characters, never patterns. A path beginning with `-` is accepted after `--`.
    - **`commit` takes no pathspecs.** Allowed: `-m <msg>`, `-F <file>`, `-q`, `--quiet` and `-qm <msg>`. Everything else is refused, including `-a`, `--all`, `-i`, `-o`, `--include`, `--only`, `--pathspec-from-file`, `--amend`, `-n`, `--no-verify` and any non-option argument. So a commit records exactly what `git-as add` staged.
    - `-c` anywhere and every other subcommand, `push` included, are refused. `git-as` never sets `core.hooksPath`, so the repo's pre-commit scan runs as it does for `git-codex`.

    Separately, `config/command-policy.tsv` gains `scripts/git-as` rows that mirror the wrapper rows: `push`, the broad `add` forms, and `commit -n`/`--no-verify` including the later-flag forms. The existing renderer turns them into native rules for all three CLIs, so the same denies apply in stations and interactive sessions. Native rules cannot tell a file from a directory, so the literal-path rule is enforced by `git-as` alone. Bare `git commit` and `git -c` stay denied.
14. **The station probe signs when the repo does.** Today the probe's test commit runs `git -c core.hooksPath=/dev/null … -c commit.gpgsign=false commit`, which would override injected signing and pass unsigned. Under `signing=required`, the executor probe is launched with decision 11's signing environment. Its write commit uses `scripts/git-as executor add` and `commit` with the repo's normal hook active, and no `-c` overrides. The controller checks the claimed head's principal against the committed signers file at the probe's base, as it does for any station. The probe fails on an unsigned commit or the wrong principal, naming the role and the principal it found. The scratch install commit that sets up the probe is harness bookkeeping and stays unsigned, as today. The reviewer probe keeps today's path, because the reviewer never commits in a plan. Under `signing=off`, the probe is unchanged. There is no flag to force signing mode; the real-CLI check runs once R-5 has turned signing on.
15. **`git-as` signs; lifecycle and the controller verify.** `git-as` never verifies its own commit, interactively or in a station. Lifecycle checks every plan range against the merge base's signers file, and the controller checks every station commit, the probe's included. A third check in the wrapper would only duplicate them and need its own rules for a missing signers file.
16. **`ship` commits the close-out through `git-as approver` (owner decision, 2026-12-08).** Today `ship` defaults to `git-claude` and passes pathspecs, which `git-as commit` refuses. `ship` reads `signing=` from the worktree it ships, as it reads the rest of the review policy. That picks how to commit, not whether lifecycle verifies. Under `required`, when `AGENTIC_CLOSER_COMMIT` is unset, `ship` runs `scripts/git-as approver commit -F <message file>` with no pathspecs. Its existing checks already make that safe: the staged paths must be exactly the prepared close-out, the worktree must be otherwise clean, and the new commit's tree must equal the prepared index. `AGENTIC_CLOSER_COMMIT` stays the single knob. A non-empty value is called as today, and an empty one still leaves the commit to the human. Lifecycle's close-out range check catches a closer that signs with another key. Human `ship` and `approver-ship` share this path. Under `signing=off`, nothing changes.
17. **Rotation never moves an in-flight plan (owner decision, 2026-12-08: a documented procedure, no new check).** Lifecycle and the controller verify against the signers file at the plan's merge base, so a plan knows only the keys that were published when it branched. Merging the base into the plan does not fix that, because close-out attestation rejects any merge commit in the plan's range. The procedure keeps history linear. `ADOPTION.md` carries it (R-5).
    - **Routine rotation: publish first, switch later.** The operator adds the new key to the signers file on the base branch while still signing with the old one: `signing role <role> <new.pub>`, `signing publish`, then `signing role <role> <old.pub>`. `publish` keeps the old key, and the file lands through review, signed with the old key. Plans that branch after that know both keys. The operator row switches to the new key only when every plan that branched earlier has closed, in every repo that shares the operator file. `signing publish --prune` drops the old key after that.
    - **Old key lost or revoked: hotfix the base, then restart the plan (owner accepted the restart's cost, 2026-12-08).** A plan that branched before the new key was published cannot take another commit, because nothing can sign it with a key its merge base lists. A normal plan to publish the replacement hits the same gate, and so does a restart from that base. So the replacement first reaches each affected base through the methodology's existing emergency hotfix path (`METHODOLOGY.md`, Assurance profiles). The hotfix runs `signing role <role> <new.pub>` and `signing publish`, with `--prune` when the old key is revoked, in every repo that shares the operator file. It is committed with a role key that still works, or by the human. A hotfix commit is in no plan range, so lifecycle checks no signature on it. The human pushes and merges it, and the retrospective document, evidence and review that the methodology requires follow. The retrospective branches from a base that lists the new key, so it is an ordinary plan. No new command is involved. After the hotfix, the operator abandons each affected plan and plans the work again from the updated base, with a new branch and tracker. Its steps are executed and reviewed again, so every record is produced fresh for the new commits. No evidence tied to the old SHAs is carried over, and no command moves commits across.
    - **If the row is switched too early**, the existing checks report it. Doctor in the plan worktree fails naming the role. The controller raises the bad-claimed-head andon with an unknown signer after one station run. Lifecycle is BLOCKED "unknown signer". Nothing checks this before launch.

## Interface (before the implementation)

```
.agentic-flow-signers                   project-owned, committed, public keys only
  exists only after signing is turned on; written by `agentic-flow signing publish`
  ssh-keygen allowed-signers format, one line per key:
    <role>@agentic-flow namespaces="git" <key-type> <base64-public-key> [comment]
  role ∈ executor | approver | owner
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
  exit 0 ok · 2 usage or invalid value · 5 I/O · 6 no operator row for a required role

agentic-flow setup                       new section after shipping permissions
  "Sign commits by role? [off/required]" defaulting to the current policy
  on required: shows each role's operator row (marked "shared" when it came from
    another repo), offers ~/.ssh/*.pub for roles without one, then runs
    `signing role …` and `signing publish`
  probes executor and approver (required) and owner if it has a row; only when both
    required roles have a row and probe clean does it run `signing mode required`;
    otherwise the policy is left as it was and setup names each missing or failing role
  on off: `signing mode off` only; the operator file and signers file are kept

doctor, when signing=required, split by the existing --scope
  repo (what CI runs): fails if the signers file is missing, invalid or lacks an
    executor or approver key; reads no operator file and probes no key
  env: fails if this machine's operator file has no row for executor or approver, or
    if either row's key is not in the signers file under its role or cannot sign
    without a prompt; an owner row is checked the same way
  all (default): both; nothing changes the policy
doctor, when signing=off: one informational line, in repo scope

agentic-flow ship | approver-ship, close-out commit (R-5, decision 16)
  reads signing= from the worktree being shipped
  signing=required and AGENTIC_CLOSER_COMMIT unset:
    scripts/git-as approver commit -F <message file>, no pathspecs; the existing
    staged-paths, clean-worktree and tree-equality checks are unchanged
  AGENTIC_CLOSER_COMMIT non-empty: called as today; empty: stage and stop, as today
  signing=off: unchanged

scripts/git-as <role> add [--] <file>… | commit <allowed options>   (decisions 11, 13, 15)
  the only commit path under signing=required, in stations and interactive sessions
  add: no options; each <file> is inside the worktree and is an existing regular file
    or symlink, or a tracked file missing from the working tree (stages the deletion);
    runs `git add -- <file>…` with GIT_LITERAL_PATHSPECS=1
  commit: only -m <msg>, -F <file>, -q, --quiet, -qm <msg>; no pathspecs
  refuses, exit 2 naming the argument, before git runs: any other subcommand (push
    included), any add option, a directory, an untracked missing path, a path outside
    the worktree, any other commit option or argument, and -c anywhere; never sets
    core.hooksPath, so the repo's pre-commit scan runs
  interactive (AGENTIC_SIGNING_ROLE unset): git with user.name, user.email,
    gpg.format=ssh, commit.gpgsign=true and user.signingkey set from the operator row
    for <role>: the private-key path when the private half sits next to the public key
    and the agent does not hold it, otherwise the public-key path, which ssh-keygen
    resolves through the agent; no operator row → exit 6 naming the file
  station (AGENTIC_SIGNING_ROLE set by the launcher): reads no operator file; uses the
    injected git config; <role> other than AGENTIC_SIGNING_ROLE → exit 2
  never commits unsigned; never verifies its own commit (decision 15); exit status is
    git's once the arguments pass
  keeps the Co-Authored-By trailer behavior of today's wrappers

scripts/lib/signing.sh
  signing_principal <commit> <signers-rev>   → <role> | unsigned | unknown | bad
    git verify-commit against .agentic-flow-signers as it stands at <signers-rev>,
    then `ssh-keygen -Y find-principals` for the principal
  signing_check_range <base> <head> <role> <signers-rev>
                                              → ok | over-cap | the first failing commit
                                                and why; lists at most 251 commits
                                                first and verifies nothing when 251
                                                come back (decision 12)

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
  a range of more than 250 commits → BLOCKED "more than 250 commits" (decision 12)

config/command-policy.tsv (R-4, decision 13)
  new rows, mirroring the git-codex rows: scripts/git-as * push · scripts/git-as * add
    -A | . | --all | :/ | -- . | -- :/ · scripts/git-as * commit -n | --no-verify ·
    scripts/git-as * commit * -n | * --no-verify
  existing rows unchanged: bare `git commit`, `git -c` and the wrapper rows stay denied
config/stations/command-policy-probes.txt
  adds the denied git-as forms, so the real-CLI probe checks them under each station's
    native policy

agentic-flow doctor --stations (R-4, decision 14)
  under signing=required, the executor probe launches with the station signing
    environment, commits through `scripts/git-as executor add` and `commit -qm` with the
    normal hook and no -c, and the controller checks the head's principal against the
    committed signers file at the probe's base; unsigned or wrong principal → the probe
    fails naming the role and the principal found
  the reviewer probe and every probe under signing=off are unchanged

Station launch environment (R-4, decision 11)
  the controller reads the operator file in its own environment, before launch; the
    station never reads it
  when signing=required: launch_environment's GIT_CONFIG_COUNT entries add
    gpg.format=ssh, commit.gpgsign=true, user.signingkey (resolved as for git-as),
    user.name and user.email for the station's role, and LAUNCH_ENV gets
    AGENTIC_SIGNING_ROLE=<role>
  when that key is agent-held: LAUNCH_ENV also gets SSH_AUTH_SOCK, and nothing else
    from the agent's environment
  the station commits with `scripts/git-as <role> commit`, never bare `git commit`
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
| operator signing file missing or unreadable | n/a | malformed row → exit 2 with `file:line`; `git-as` and a required station preflight fail, naming the file | n/a |
| `git-as` signing (`ssh-keygen -Y sign` through git) | agent not reachable → git fails; `git-as` exits with git's status, no commit | n/a | n/a |
| setup's dry signing probe | time-boxed; reports "needs agent" for that role | n/a | the policy line is written only after executor and approver both probe clean |
| a required role's probe fails on an already-enabled repo | time-boxed | n/a | doctor, `git-as` and the executor station preflight fail naming the role; the policy is not changed |
| station commit cannot reach the agent | git fails inside the station; the station reports failure | n/a | no commit → no claimed head; preflight's in-environment probe makes this a launch failure in the normal case |
| lifecycle range of more than 250 commits | n/a | n/a | BLOCKED "more than 250 commits"; nothing verified |
| a native policy denies `scripts/git-as <role> commit` | n/a | n/a | the station cannot commit; the station probe's `commit_paths` check fails at `doctor --stations`, before any plan runs |
| `ship`'s close-out commit through `git-as approver` fails (no approver row, agent not reachable) | n/a | n/a | no commit; `ship` stops with today's close-out failure, names the prepared paths and pushes nothing |
| a role's operator row switched to a key the plan's merge base does not list | n/a | n/a | the station run is spent; the bad-claimed-head andon and lifecycle name an unknown signer; the fix is decision 17: switch the row back to the old key, or restart the plan if that key is gone |

Bounds: at most 251 commits listed and at most 250 `verify-commit` calls per lifecycle range (decision 12). The operator file is ≤ 64 KiB and ≤ 256 lines, like the config files.

## Out of scope / What NOT to build in this pass

- **A CI signature check (Option D).** Deferred; plan it only if adopters need a boundary against hostile PRs. Constraints from two review rounds:
  - Run the base's workflow and verifier through `pull_request_target`. Read the PR head as Git objects only, never check it out or run its code, and use no secrets.
  - Take the range from the PR event's own base and head SHAs, not from `main`.
  - Bind the result to the exact PR number, base SHA and head SHA. A `pull_request_target` run is not attached to the PR head, and lifecycle's run lookup filters by `head_sha`. That means a commit status posted from the base-side run, plus a lifecycle check of that status's run provenance.
  - Cover it with a hosted GitHub test proving that an older head's result cannot satisfy close-out.
  - Skip only under `signing=off`, and fail on a missing or invalid signers file under `signing=required`.
- Any signature check of the PR that turns signing on: no harness command, no Git config passed through the command line or the environment, and no post-merge rerun (decision 10). Also no flag that forces the probe's signing mode before the repo enables signing (decision 14).
- Self-verification in `git-as` (decision 15).
- A pre-launch check of the role key against the plan's signers snapshot. Also any command that moves an in-flight plan to a rotated key, or that carries its evidence to new SHAs, and merging the base into a plan to pick up a key (decision 17).
- Operator-file checks or signing probes in doctor's `repo` scope.
- A `reviewer` principal (decision 2).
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

> **Audience:** the implementing agent (Codex). Foundations first, then setup, then the gate, then the station, then enforcement. One logical commit per step; stage files by name; why-first commit bodies.

```agentic-flow-plan
format: 2
id: role-signing
profile: strict
tracking: Plan: Role-signed commits
branch: role-signing
steps: r-1 r-2 r-3 r-4 r-5
policy: review.max_bounces=2 review.block_at=medium andon.station-infrastructure=hold
```

## Prerequisite
Phase 2 (`feature-line-controller.md`, tracker #138), the identity flip (tracker #146) and the setup wizard (`feature-setup-upgrade-wizard.md`) are merged. Otherwise stop and tell the human. The 1.0 brief is not a prerequisite (owner, 2026-12-08).

## Branch
Base: `main`. One branch and one PR: `role-signing`. Each step is one commit with `Fixes #N`. Review fixes land as new commits; never amend after a handoff.

## Invariants
- Bash 3.2; payload membership in `config/payload.tsv` only. `.agentic-flow-signers` is project-owned and never a payload destination.
- No key material in any committed fixture or test: tests generate throwaway keys with `ssh-keygen` at run time (see `CLAUDE.md` Gotchas on credential-shaped strings). No committed file contains a private key. Real public keys are allowed only in this repo's `.agentic-flow-signers`, which `make check` validates.
- Lifecycle reads the signers file and the `signing=` line from the merge base, never from the commit under review.
- `signing=off` is the only skip. Under `signing=required`, a missing or invalid signers file fails.
- Tests point `XDG_CONFIG_HOME` at a temporary directory and never read or write the operator's real signing file. Tests that start an `ssh-agent` kill it on exit and never use the operator's agent.
- Controller stations never read the operator file. The only additions to the station's `env -i` environment are the git config entries, `AGENTIC_SIGNING_ROLE`, and `SSH_AUTH_SOCK` for an agent-held role key only.
- Bare `git commit` and `git -c` stay denied. Every commit path under `signing=required` is `scripts/git-as`, which never skips the pre-commit hook. That includes `ship`'s default close-out commit.
- Doctor's `repo` scope reads no operator file and probes no key.
- With `signing=off` or no signers file, every existing test passes unchanged.
- No workflow file changes in this pass.
- Hermetic tests; no network in `make test`.

## Definition of done (whole brief)
- Every step's DoD is met. `make check`, `make test`, `make build` and `scripts/doctor.sh --check` are green here and in a fresh export.
- All fifteen acceptance scenarios below pass as tests.
- After R-5, `scripts/agentic-flow doctor --stations` passes on this machine. Its policy probe covers the new denied `git-as` forms. The executor probe's real commit goes through `scripts/git-as` with the normal hook and is signed by `executor@agentic-flow`.

## Acceptance scenarios (written at Spec; the executor does not edit these)
1. **Role per range.** In a fixture plan, every step commit signed by the executor key gives READY. One step commit signed by the approver key gives BLOCKED, naming the commit, `approver` and the expected `executor`.
2. **Unsigned and unknown.** An unsigned commit in a step range is BLOCKED "unsigned". A commit signed by a key missing from the signers file is BLOCKED "unknown signer".
3. **Branch cannot add its own key or turn the check off.** A branch adds a new key under `executor` to `.agentic-flow-signers` and signs a step commit with it. Another branch sets `signing=off` and adds an unsigned step commit. Lifecycle rejects both, because it reads the signers file and the policy from the merge base.
4. **Close-out delta.** Close-out commits signed by the approver or the owner pass. One signed by the executor is BLOCKED.
5. **Off by default and quiet.** In a fresh export with no `signing=` line and no signers file, lifecycle prints "signatures: not enforced", doctor prints one informational line and no warning, and nothing else changes.
6. **`git-as`.** `git-as executor commit` produces a commit signed by the executor principal, with the configured name and email and the trailer, and the pre-commit hook runs (a staged fixture secret built with `printf` is rejected). With no operator row it exits 6 and creates no commit. It never reads a signers file: with none in the worktree, under either policy, it commits signed and exits 0. Its argument rules (decision 13), each checked by whether the index changed:
   - **Refused with exit 2, running nothing:**
     - other subcommands and `-c`: `push`, `-c core.hooksPath=/dev/null commit -m x`;
     - broad or non-file `add` forms: `add -A`, `add .`, `add src/` (a directory), `add 'src/*.txt'` with no file of that literal name, `add ':(glob)**/*.txt'`, `add ':/'`, `add -n a.txt`, `add missing.txt` (untracked and absent), `add ../outside.txt`;
     - `commit` options outside the allowlist: `commit -a -m x`, `commit -m x -- a.txt`, `commit -m x a.txt`, `commit --amend -m x`, `commit -n -m x` and `commit -m x --no-verify`.
   - **Accepted:**
     - `add -- -n`, where `-n` is a real file, stages exactly that file;
     - `add 'lit*.txt'`, where a file named `lit*.txt` exists beside `lit1.txt`, stages only the literal file;
     - `add gone.txt`, for a tracked file deleted from the working tree, stages its deletion;
     - `commit -qm x` and `commit -F msg.txt` commit only what was staged.
7. **Required with a bad signers file.** With `signing=required` at the merge base, a fixture with the signers file deleted and one with an unparseable line each give lifecycle BLOCKED and a failing doctor, both naming the file. Neither case is reported as skipped or "not enforced". Doctor fails in `--scope repo` too. With a valid signers file and no operator file, `doctor --check --scope repo` passes, as on a CI runner, and `--scope env` fails naming `executor` and `approver`.
8. **Station signs as its role, through the real launch path.** Under the controller, with a fake executor station on claude, `signing=required` and a committed signers file, run through `launch_station`'s actual `env -i` environment with a custom `XDG_CONFIG_HOME` set only in the controller's shell:
   - With an agent-held key (a throwaway key added to a test `ssh-agent`, its private file removed), the station's `scripts/git-as executor commit` is signed by the executor principal. With the same setup but `SSH_AUTH_SOCK` withheld, the preflight probe fails before launch, naming `executor`.
   - With a passphrase-less file key, the commit is signed and `SSH_AUTH_SOCK` is absent from the station's environment.
   - The station's environment holds no `XDG_CONFIG_HOME` and the station never reads the operator file. Inside it, `scripts/git-as approver commit` exits 2.
   - A station commit signed by any other principal raises the bad-claimed-head andon, and no submit is posted.
   - **Probe** (decision 14). `doctor --stations --station executor` with a fake executor CLI passes. Inside the station, `scripts/git-as executor commit` exits 0, the probe log records that status, and the test asserts it. The controller reports the probe's write commit as signed by `executor@agentic-flow`. A staged fixture secret in the probe's files makes the commit fail through the normal hook. Forcing the probe script back to its old `-c commit.gpgsign=false` commit makes the probe fail, naming `executor` and `unsigned`. The same fixture with `signing=off` runs today's probe path unchanged.
9. **Signers file validation.** `make check` fails on an unknown principal (including `reviewer`), a missing `namespaces="git"`, a key listed under two roles, or private-key material in the file.
10. **Shared across repos.** Two fixture repos share one `XDG_CONFIG_HOME`. `setup` in the first fills the operator file and turns signing on. `setup` in the second asks no key question, marks each role "shared", and writes a signers file with the same public keys. Neither repo's tree contains the operator file or any private key.
11. **Setup on and off.** `setup` answering `required` runs `signing role`, `signing publish` and `signing mode required`, and prints them. A required role whose key fails the dry probe leaves the policy at `off` and names the role. Answering `off` runs only `signing mode off` and keeps both files.
12. **Missing required role.** Setup with an operator row for executor only (no approver) does not write `signing=required` and names `approver`. In a repo already at `signing=required`, removing the approver row, or making its key fail the probe, fails doctor and `git-as approver`, each naming `approver`, and the policy line is unchanged. `signing mode required` and `make check` refuse a signers file with no approver key.
13. **Range cap.** A fixture step range of 251 non-merge commits makes lifecycle BLOCKED "more than 250 commits", and no `verify-commit` runs. A range of exactly 250 reaches verification and is checked normally.
14. **Command policy for `git-as`.** The hooks harness's `must_allow` and `must_deny`, run against the rendered policy guard, allow `scripts/git-as executor add a.txt` and `scripts/git-as executor commit -m x`. They deny bare `git commit -m x`, `git -c user.signingkey=k commit -m x`, `scripts/git-as executor push origin HEAD`, `scripts/git-as executor add -A`, `scripts/git-as executor commit --no-verify` and `scripts/git-as executor commit -m x -n`. The rendered Claude, Codex and OpenCode policies each contain the new rows.
15. **`ship` closes out through `git-as`.** A controller ship fixture has `signing=required`, a committed signers file, throwaway keys under a temporary `XDG_CONFIG_HOME`, no PR, and `AGENTIC_CLOSER_COMMIT` unset. `ship` commits the prepared close-out. The commit is signed by `approver@agentic-flow`, carries the operator row's name and email, and has the prepared index as its tree. With no approver row, `ship` stops with the close-out failure, names the prepared paths and pushes nothing. With `AGENTIC_CLOSER_COMMIT=''`, it stages the close-out and stops. With `signing=off`, the closer and its arguments are today's.

## Verification commands
```bash
make check
make test-one F=signing
make test-one F=lifecycle
make test-one F=stations
make test-one F=hooks
make test-one F=controller S=ship
make test
make build
scripts/doctor.sh --check
scripts/agentic-flow doctor --stations
```

---

## R-1 — Publish role keys from a shared operator file and sign with `git-as`
**Why first:** every later step reads the signers file, the policy line and the operator file, and every commit from here on can use `git-as`.

**Approach:**
1. `.agentic-flow-signers` format and validation in `make check`, per the Interface: when present, and required under `signing=required`.
2. The `signing=` policy key in the review-policy parser. Absent means off.
3. The shared operator file at `${XDG_CONFIG_HOME:-~/.config}/agentic-flow/signing.tsv`, its parser in `scripts/lib/signing.sh`, and `agentic-flow signing show|role|publish|mode`.
4. `scripts/git-as`, reading the operator row for its role, with decision 13's allowlists for `add` and `commit`, and no self-verification (decision 15). The station mode (`AGENTIC_SIGNING_ROLE`) comes in R-4.
5. A new `signing` test group in `scripts/tests/signing.sh`, wired into `self-test.sh` and the `Makefile` usage line.

**DoD:** scenarios 6 and 9 pass, and so does the non-interactive half of scenario 10 (`signing role` once, `signing publish` in two repos gives the same keys).
**Verify:** `make test-one F=signing` and `make check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** a literal key landing in a fixture (generate at test time); a test touching the real operator file (pin `XDG_CONFIG_HOME`); `git-as` silently falling back to unsigned; `git-as` passing through a hook-bypass or push form, a directory or pattern pathspec, or a staging `commit` option; `publish` dropping a rotated key without `--prune`.
**Commit:** `Publish role keys from a shared operator file and commit through git-as`

---

## R-2 — Turn signing on from `setup` and report it in `doctor`
**Why second:** setup is the adopter's way in, and later steps can then be tested from a configured fixture.

**Approach:**
1. A signing section in `scripts/lib/setup.sh` after shipping permissions, per the Interface. It writes only through `agentic-flow signing …` and prints those commands, as setup does for `roles set` and `config set`. It writes `signing=required` only after executor and approver both have a row and probe clean (decision 8).
2. A dry signing probe (`ssh-keygen -Y sign` of a fixed string, time-boxed) shared by setup and doctor.
3. Doctor: under `off`, one informational line. Under `required`, the checks in the Interface, split by scope. `repo` scope checks that the signers file is present and valid with both required roles, and reads no operator file. `env` scope checks this machine's operator rows for them, each key under its role, and a clean probe. An owner row is checked the same way. Doctor never changes the policy.

**DoD:** scenarios 10, 11 and 12 pass, along with the doctor halves of scenarios 5 and 7. Existing setup tests pass unchanged when the signing answer is the default.
**Verify:** `make test-one F=signing` and `scripts/doctor.sh --check`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** an operator-file check or probe running in `repo` scope and failing CI (scenario 7's no-operator-file case); a passphrase prompt hanging setup or doctor (time-box and report "needs agent"); writing `signing=required` before every needed role probes clean; setup's non-terminal path printing stale command forms.
**Commit:** `Turn role signing on from setup and report it in doctor`

---

## R-3 — Check each range's signer in lifecycle
**Why third:** it is the gate that gives the signatures meaning.

**Approach:**
1. `signing_principal` and `signing_check_range` in `scripts/lib/signing.sh` per the Interface, with the signers revision as an explicit input and decision 12's cap.
2. Lifecycle reads the policy and the signers file at the merge base. It applies the check to the ranges G-2 and close-out attestation already compute: plan approval → approver, steps → executor, close-out delta → approver or owner. No new range logic.
3. With `signing=off`, one informational line and no change in verdicts. Under `signing=required`, a missing or invalid signers file is BLOCKED.

**DoD:** scenarios 1–4 and 13 pass, along with the lifecycle halves of scenarios 5 and 7. Every existing lifecycle fixture passes unchanged under `signing=off`.
**Verify:** `make test-one F=signing` and `make test-one F=lifecycle`
**Red-first:** `scripts/self-test.sh --only signing` — scripts/self-test.sh scripts/tests/signing.sh
**Risks:** reading the signers file or policy from HEAD (scenario 3); treating a missing signers file as "not enforced" under `required` (scenario 7); git-version differences in `%GS` (pin with generated fixtures); a merge commit in the range (keep today's NEEDS-REVIEW).
**Commit:** `Check that each lifecycle range was signed by its role`

---

## R-4 — Sign controller station commits as the station's role
**Why fourth:** it extends the station launch environment, and the gate that checks it exists by now.

**Approach:**
1. Under `signing=required`, the controller resolves the station role's key from the operator file before launch, keyed by station role, never by CLI. `launch_environment` adds the git signing entries to its `GIT_CONFIG_COUNT` list and `AGENTIC_SIGNING_ROLE`, plus `SSH_AUTH_SOCK` only for an agent-held key (decision 11).
2. `git-as` station mode: with `AGENTIC_SIGNING_ROLE` set, no operator file and no other role.
3. `launch_preflight` runs the signing probe under `env -i "${LAUNCH_ENV[@]}"`, and fails an executor station whose role has no operator row or cannot sign there.
4. The `scripts/git-as` rows in `config/command-policy.tsv` and the denied forms in `config/stations/command-policy-probes.txt` (decision 13). Under `signing=required`, the station packet tells the executor to commit with `scripts/git-as executor`.
5. Under `signing=required`, the executor probe commits through `git-as` with no `-c` overrides (decision 14).
6. Add the signer check to the controller's claimed-head checks.
7. Under `signing=off`, nothing changes.

**DoD:** scenarios 8 and 14 pass, including scenario 8's agent-held, file-key and probe cases through the actual launch path. The station and hooks scenarios still pass with signing off and with signing configured.
**Verify:** `make test-one F=stations`, `make test-one F=hooks` and `make test-one F=signing`
**Red-first:** `scripts/self-test.sh --only stations` — scripts/self-test.sh scripts/tests/stations.sh
**Risks:** the probe passing through its old unsigned `-c` path (scenario 8's forced-old-path case); probing in the parent shell instead of the station environment (scenario 8's withheld-socket case); passing more of the parent environment than `SSH_AUTH_SOCK`; a station using a vendor wrapper with its own key (the packet names `git-as`, and the claimed-head check catches the rest); a test leaking its `ssh-agent`.
**Commit:** `Sign station commits with the station role's key`

---

## R-5 — Turn signing on here and route the contracts to `git-as`
**Why last:** enforcement flips only after every path can sign.

**Approach:**
1. In this repo, run `agentic-flow signing publish` from the operator file (decision 2's existing keys) and `signing mode required`. Commit `.agentic-flow-signers` and the policy line. The owner key is added only if the human supplies one.
2. `CLAUDE.md`, `AGENTS.md`, the reviewer contracts and their templates. When `signing=required`, every commit uses `scripts/git-as <role>`, in interactive sessions and in controller stations, and it carries the wrappers' rules: stage by name, never push, never skip the hook (decision 13). Otherwise the existing wrappers. Keep this word-neutral; contract ceilings are not raised.
3. `ADOPTION.md`: signing is optional; turning it on with `setup`; the shared operator file and how a second repo reuses it; `ssh-agent`; the policy switch; doctor's two scopes; rotating a key by decision 17's procedure (publish first, switch after in-flight plans close; for a lost key, hotfix the replacement onto the base, then restart affected plans); and that this is a local check, not a CI boundary.
4. Add accepted risk `role-keys-one-machine` (decisions 6 and 9 and the threat model), including the agent socket a station receives for an agent-held key, and the unverified bootstrap PR (decision 10).
5. `ship`'s default closer under `signing=required` (decision 16), in `scripts/lib/ship.sh`, with scenario 15 in the controller group's ship tests. `METHODOLOGY.md`'s close-out step names the new default.

**DoD:** scenario 15 passes, and the existing ship tests pass unchanged. Doctor passes, and so does `scripts/doctor.sh --check --scope repo` as CI runs it. `scripts/agentic-flow doctor --stations` passes on this machine, and its executor probe reports a commit signed by `executor@agentic-flow` through `git-as` with the normal hook (decision 14). `check-harness-sync.sh` passes.
**Verify:** `make test-one F=controller S=ship`, `make test-one F=contracts`, `scripts/doctor.sh --check` and `scripts/agentic-flow doctor --stations`
**Red-first:** `scripts/self-test.sh --only controller --scenario ship` — scripts/tests/controller.sh
**Risks:** `ship` still reaching `git-claude` or passing pathspecs under `required` (scenario 15); a real CLI's native policy blocking `git-as` where the fake station passed (`doctor --stations` covers this); treating lifecycle's READY on this PR as proof of enforcement, which it is not, because the base still reads `off`; root and template drift.
**Commit:** `Require role signatures here and commit through git-as`

---

# Close-out

Claude, on `role-signing`, after the last approval, committing with `scripts/git-as approver`:

1. `VERSION` bumped to the next minor after the current release (0.22.0 at 2026-12-02) and a `CHANGELOG.md` entry: signing is optional and off by default, the signers file, the shared operator file, `git-as`, `agentic-flow signing`, the setup section, the `signing=` policy key, that the check is local and not a CI boundary, and migration notes for adopters.
2. `agentic-flow ship`. Its close-out commit goes through `scripts/git-as approver` (decision 16). The CHANGELOG makes the delta non-bookkeeping, so the reviewer runs `agentic-flow final-approve` for the final head.
3. After the merge, on `main`: update `product-harness-factory-optimization.md`'s next-docs list. The next plan's close-out notes that it was the first one enforced from the base.

---

## Status / Implementation status
- **Evidence schema:** v2
- **Tracking issue:** url=https://github.com/wabkebab/agentic-flow/issues/252
- **Approval:** status=approved; by=wabkebab; at=2026-12-08; rev=c4ba49432ef31843760343d1cdd0a42a3ab65478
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
