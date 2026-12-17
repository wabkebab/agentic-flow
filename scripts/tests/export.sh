#!/usr/bin/env bash
# Sourced by self-test.sh; shared fixture context is intentional.
# shellcheck disable=SC1091,SC2034,SC2153,SC2164,SC2329 # Dispatcher globals (including ROOT), indirect fixture calls, inherited errexit.
if [ -f "$ROOT/scripts/export.sh" ]; then
  # Snapshot once, then hard-link unchanged files into private directory trees.
  # The files mutated by export cases become private copies below.
  source_snapshot
  snapshot_digest=$(tree_digest "$SOURCE_SNAPSHOT")
  SOURCE_FIXTURE="$TMP/source"
  link_snapshot_files "$SOURCE_FIXTURE"
  for mutable in .claude/skills/create-tags/SKILL.md config/payload.tsv \
    .codex/hooks.json CLAUDE.md templates/harness/CLAUDE.md docs/README.md; do
    rm "$SOURCE_FIXTURE/$mutable"
    cp -p "$SOURCE_SNAPSHOT/$mutable" "$SOURCE_FIXTURE/$mutable"
  done
  # The source fixture omits live lifecycle docs, so regenerate its derived index.
  "$SOURCE_FIXTURE/scripts/docs-index.sh" >/dev/null

  # Own the fixture's Git configuration while preserving the source HEAD
  # used by the version-stamp assertion.
  git -C "$SOURCE_FIXTURE" init -q
  git -C "$SOURCE_FIXTURE" fetch --quiet "$ROOT" HEAD
  git -C "$SOURCE_FIXTURE" update-ref HEAD FETCH_HEAD
  # shellcheck source=scripts/lib/git-guards.sh
  . "$ROOT/scripts/lib/git-guards.sh"
  git_guard_enable "$SOURCE_FIXTURE" > "$TMP/source-fixture-hooks.log" 2>&1 \
    || { cat "$TMP/source-fixture-hooks.log" >&2; fail 'could not register the Git hooks in the source fixture'; }
  if source_origin=$(git -C "$ROOT" remote get-url origin 2>/dev/null); then
    git -C "$SOURCE_FIXTURE" remote add origin "$source_origin"
  fi

  # Export may not copy a stale generated adapter or create a partial target.
  printf '\nstale copy\n' >> "$SOURCE_FIXTURE/.claude/skills/create-tags/SKILL.md"
  cmp -s "$SOURCE_FIXTURE/.claude/skills/create-tags/SKILL.md" \
    "$SOURCE_SNAPSHOT/.claude/skills/create-tags/SKILL.md" \
    && fail 'mutable fixture did not isolate the changed skill'
  DRIFT_TARGET="$TMP/drift-export"
  "$SOURCE_FIXTURE/scripts/export.sh" "$DRIFT_TARGET" >/dev/null 2>&1 \
    && fail "export accepted a stale generated skill"
  assert_no_file "$DRIFT_TARGET"
  rm "$SOURCE_FIXTURE/.claude/skills/create-tags/SKILL.md"
  ln "$SOURCE_SNAPSHOT/.claude/skills/create-tags/SKILL.md" \
    "$SOURCE_FIXTURE/.claude/skills/create-tags/SKILL.md"

  assert_active_ci_workflow "$SOURCE_FIXTURE/.github/workflows/ci.yml"
  if grep -Eq 'agentic-flow-assurance|assurance\.sh' \
      "$SOURCE_FIXTURE/.github/workflows/ci.yml" "$SOURCE_FIXTURE/templates/ci/ci.yml"; then
    fail "CI workflow varies required checks with assurance state"
  fi

  printf '%s\n' '{}' > "$SOURCE_FIXTURE/.codex/unclassified.json"
  AGENTIC_PROJECT_ROOT="$SOURCE_FIXTURE" \
    "$SOURCE_FIXTURE/scripts/check-payload-manifest.sh" >/dev/null 2>&1 \
    && fail "payload coverage accepted an unclassified Codex adapter file"
  rm -f "$SOURCE_FIXTURE/.codex/unclassified.json"

  # A wholly new adapter-shaped directory (not just a stray file inside a known one, #18)
  # must fail until it is classified, then pass once it is.
  cp "$SOURCE_FIXTURE/config/payload.tsv" "$TMP/payload.tsv.orig"
  mkdir -p "$SOURCE_FIXTURE/.cursor"
  printf '%s\n' '{}' > "$SOURCE_FIXTURE/.cursor/hooks.json"
  AGENTIC_PROJECT_ROOT="$SOURCE_FIXTURE" \
    "$SOURCE_FIXTURE/scripts/check-payload-manifest.sh" >/dev/null 2>&1 \
    && fail "payload coverage accepted a brand-new unclassified adapter directory"
  printf '.cursor\t.cursor\tsource-only\tnone\tsource-only\n' >> "$SOURCE_FIXTURE/config/payload.tsv"
  AGENTIC_PROJECT_ROOT="$SOURCE_FIXTURE" \
    "$SOURCE_FIXTURE/scripts/check-payload-manifest.sh" >/dev/null 2>&1 \
    || fail "payload coverage still rejected a newly classified adapter directory"
  cp "$TMP/payload.tsv.orig" "$SOURCE_FIXTURE/config/payload.tsv"
  rm -rf "$SOURCE_FIXTURE/.cursor"

  # A source-only manifest entry naming a DIRECTORY, not just a file, must exclude the
  # whole subtree on export (#17) — is_excluded() used to compare source-only paths by
  # exact equality, so a directory entry matched nothing and its contents were copied
  # straight through. Uses its own throwaway destination so it never touches $TARGET,
  # which later assertions in this section depend on staying in its original state.
  mkdir -p "$SOURCE_FIXTURE/scripts/private_probe"
  printf '%s\n' "should never leave the source repo" \
    > "$SOURCE_FIXTURE/scripts/private_probe/tool.sh"
  printf 'scripts/private_probe\tscripts/private_probe\tsource-only\tnone\tsource-only\n' \
    >> "$SOURCE_FIXTURE/config/payload.tsv"
  SOURCE_ONLY_DIR_TARGET="$TMP/source-only-dir-target"
  "$SOURCE_FIXTURE/scripts/export.sh" "$SOURCE_ONLY_DIR_TARGET" >/dev/null
  assert_no_file "$SOURCE_ONLY_DIR_TARGET/scripts/private_probe"
  assert_no_file "$SOURCE_ONLY_DIR_TARGET/scripts/private_probe/tool.sh"
  cp "$TMP/payload.tsv.orig" "$SOURCE_FIXTURE/config/payload.tsv"
  rm -rf "$SOURCE_FIXTURE/scripts/private_probe" "$SOURCE_ONLY_DIR_TARGET"

  for ownership_dest in .agentic-flow-ownership .agentic-flow-ownership/record; do
    printf 'docs/done/.gitkeep\t%s\tcore\tpreserve\texport\n' "$ownership_dest" \
      >> "$SOURCE_FIXTURE/config/payload.tsv"
    mkdir -p "$TMP/reserved-ownership-target"
    "$SOURCE_FIXTURE/scripts/export.sh" "$TMP/reserved-ownership-target" \
      > "$TMP/reserved-ownership.out" 2>&1 && fail 'export accepted an ownership payload destination'
    grep -q 'ownership state cannot be a payload destination' "$TMP/reserved-ownership.out" &&
      [ -z "$(ls -A "$TMP/reserved-ownership-target")" ] \
      || fail 'export did not reject the reserved ownership destination before apply'
    cat "$TMP/payload.tsv.orig" > "$SOURCE_FIXTURE/config/payload.tsv"
  done

  awk -F "$(printf '\t')" 'BEGIN { OFS="\t" } $3=="codex" && $5=="export" { $3="unknown-scope" } { print }' \
    "$TMP/payload.tsv.orig" > "$SOURCE_FIXTURE/config/payload.tsv"
  "$SOURCE_FIXTURE/scripts/export.sh" "$TMP/unknown-scope-target" \
    > "$TMP/unknown-scope.out" 2>&1 \
    && fail "export accepted an unknown manifest scope"
  assert_no_file "$TMP/unknown-scope-target"
  cp "$TMP/payload.tsv.orig" "$SOURCE_FIXTURE/config/payload.tsv"

  cp "$SOURCE_FIXTURE/.codex/hooks.json" "$TMP/codex-hooks.orig"
  printf '%s\n' '{"hooks":{}}' > "$SOURCE_FIXTURE/.codex/hooks.json"
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check) >/dev/null 2>&1 \
    && fail "doctor accepted a structurally unwired Codex hook configuration"
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo) >/dev/null 2>&1 \
    && fail "repo-scope doctor accepted a structurally unwired Codex hook configuration"
  cp "$TMP/codex-hooks.orig" "$SOURCE_FIXTURE/.codex/hooks.json"
  # Removing only SessionStart must fail with that adapter's diagnostic.
  for session_adapter in .claude/settings.json .codex/hooks.json; do
    cp "$SOURCE_FIXTURE/$session_adapter" "$TMP/session-hooks.orig"
    # Replace the directory entry so a hard link cannot expose the mutation.
    jq 'del(.hooks.SessionStart)' "$TMP/session-hooks.orig" > "$TMP/session-unwired.json"
    mv "$TMP/session-unwired.json" "$SOURCE_FIXTURE/$session_adapter"
    (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo --skip-make-check) \
      > "$TMP/session-unwired.out" 2>&1 \
      && fail "doctor accepted missing SessionStart in $session_adapter"
    grep -Fq "missing $session_adapter SessionStart wired to scripts/hooks/session-context.sh" "$TMP/session-unwired.out" \
      || fail "doctor omitted the SessionStart diagnostic for $session_adapter"
    cat "$TMP/session-hooks.orig" > "$SOURCE_FIXTURE/$session_adapter"
  done
  mkdir -p "$SOURCE_FIXTURE/docs/inprogress"
  for session_doc in doctor-session-one doctor-session-two; do
    cat > "$SOURCE_FIXTURE/docs/inprogress/$session_doc.md" <<'DOCTOR_SESSION'
# Doctor session fixture
# Part B — Implementation Brief
```agentic-flow-plan
branch: doctor-session-fixture
```
DOCTOR_SESSION
  done
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --scope repo --skip-make-check) \
    > "$TMP/session-ambiguous.out" 2>&1 || fail 'doctor failed while reporting ambiguous session ownership'
  grep -Fq 'warning multiple inprogress docs name branch doctor-session-fixture; session context suppressed' "$TMP/session-ambiguous.out" \
    || fail 'doctor omitted ambiguous session branch warning'
  rm "$SOURCE_FIXTURE/docs/inprogress/doctor-session-one.md" "$SOURCE_FIXTURE/docs/inprogress/doctor-session-two.md"

  # Codex has no Claude project-root variable; doctor must reject the Claude-only form (#92).
  # shellcheck disable=SC2016 # literal hook command text being rewritten, not expanded.
  sed 's|\$(git rev-parse --show-toplevel)|\$CLAUDE_PROJECT_DIR|' "$TMP/codex-hooks.orig" \
    > "$SOURCE_FIXTURE/.codex/hooks.json"
  grep -q 'CLAUDE_PROJECT_DIR' "$SOURCE_FIXTURE/.codex/hooks.json" \
    || fail "Codex hook mutation did not apply"
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo) \
    > "$TMP/codex-claude-root.out" 2>&1 \
    && fail "doctor accepted Codex hooks that depend on the Claude project root"
  grep -q 'resolve the root with git rev-parse' "$TMP/codex-claude-root.out" \
    || fail "doctor did not name the non-portable Codex hook root"
  cp "$TMP/codex-hooks.orig" "$SOURCE_FIXTURE/.codex/hooks.json"

  # --claude-only must actually scope the export. The scope column was validated and then
  # discarded, so the flag only rewrote opt-out prose and shipped every Codex and OpenCode
  # file regardless. AGENTS.md is `core`, not `codex`, so it must survive: CLAUDE.md links
  # to it and its OPT-OUT banner is the documented Claude-only behaviour.
  SCOPED_TARGET="$TMP/scoped-export"
  mkdir -p "$SCOPED_TARGET"
  printf '# adopter contract\n' > "$SCOPED_TARGET/CLAUDE.md"
  "$SOURCE_FIXTURE/scripts/export.sh" --force --exclude-scope=codex --exclude-scope=opencode \
    "$SCOPED_TARGET" >/dev/null
  if ! cmp -s "$SOURCE_FIXTURE/templates/harness/CLAUDE.md" "$SCOPED_TARGET/CLAUDE.md" ||
    ! grep -Fxq 'origin=export' "$SCOPED_TARGET/.agentic-flow-ownership" ||
    grep -Eq '^created=.*  CLAUDE\.md$' "$SCOPED_TARGET/.agentic-flow-ownership"; then
    fail 'forced export did not overwrite without claiming an adopter file'
  fi
  assert_no_file "$SCOPED_TARGET/.codex/hooks.json"
  assert_no_file "$SCOPED_TARGET/.agents/skills/plan-to-issues/SKILL.md"
  assert_no_file "$SCOPED_TARGET/templates/shared"
  assert_no_file "$SCOPED_TARGET/.opencode/agent/code-reviewer.md"
  assert_file "$SCOPED_TARGET/AGENTS.md"
  assert_file "$SCOPED_TARGET/CLAUDE.md"
  assert_file "$SCOPED_TARGET/METHODOLOGY.md"
  assert_file "$SCOPED_TARGET/.claude/settings.json"
  assert_file "$SCOPED_TARGET/.claude/skills/plan-to-issues/SKILL.md"
  assert_file "$SCOPED_TARGET/.agentic-flow-installation"
  grep -qx standard "$SCOPED_TARGET/.agentic-flow-assurance" \
    || fail "new export did not seed Standard assurance"
  (cd "$SCOPED_TARGET" && scripts/assurance.sh set strict) >/dev/null \
    || fail "exported assurance CLI could not raise baseline"
  grep -qx 'scope=claude' "$SCOPED_TARGET/.agentic-flow-installation" \
    || fail "scoped export did not record its active Claude scope"
  grep -q '^scope=codex$' "$SCOPED_TARGET/.agentic-flow-installation" \
    && fail "scoped export recorded excluded Codex scope"
  printf '#!/bin/bash\ninvalid syntax (\n' > "$SCOPED_TARGET/scripts/their-deploy.sh"
  (cd "$SCOPED_TARGET" && scripts/shell-inventory.sh --syntax) >/dev/null 2>&1 \
    || fail "installed shell inventory included adopter-owned script"
  cp "$SCOPED_TARGET/.agentic-flow-installation" "$TMP/scoped-installation.orig"
  "$SOURCE_FIXTURE/scripts/export.sh" --exclude-scope=codex --exclude-scope=opencode \
    "$SCOPED_TARGET" >/dev/null
  "$SOURCE_FIXTURE/scripts/export.sh" --force --exclude-scope=codex --exclude-scope=opencode \
    "$SCOPED_TARGET" >/dev/null
  grep -qx strict "$SCOPED_TARGET/.agentic-flow-assurance" \
    || fail "forced export overwrote adopter assurance baseline"
  cmp -s "$TMP/scoped-installation.orig" "$SCOPED_TARGET/.agentic-flow-installation" \
    || fail "repeated scoped export changed stable installation state"
  scoped_version=$(cat "$SCOPED_TARGET/.agentic-flow-version")
  grep -q 'scripts/their-deploy.sh' "$SCOPED_TARGET/.agentic-flow-installation" \
    && fail "installation membership absorbed an adopter-owned script"

  state_rejects() { # <bad-line> <reason>
    cp "$TMP/scoped-installation.orig" "$SCOPED_TARGET/.agentic-flow-installation"
    printf '%s\n' "$1" >> "$SCOPED_TARGET/.agentic-flow-installation"
    ( # shellcheck disable=SC1091 # fixture library is created at runtime.
      . "$SOURCE_FIXTURE/scripts/lib/payload-apply.sh";
      payload_resolve_installation "$SCOPED_TARGET" "$SOURCE_FIXTURE/config/payload.tsv" ) \
      > "$TMP/state-reject.out" 2>&1 \
      && fail "installation state accepted $2"
    grep -q 'line ' "$TMP/state-reject.out" \
      || fail "invalid $2 did not name its installation-state line"
    grep -qx "$scoped_version" "$SCOPED_TARGET/.agentic-flow-version" \
      || fail "invalid $2 advanced installed version"
  }
  state_digest=$(printf '%064d' 0)
  state_rejects "file=bad  scripts/bad.sh" 'malformed digest'
  before_bad_state=$(tree_digest "$SCOPED_TARGET")
  "$SOURCE_FIXTURE/scripts/export.sh" --exclude-scope=codex --exclude-scope=opencode \
    "$SCOPED_TARGET" > "$TMP/bad-state-export.out" 2>&1 \
    && fail "export copied files despite malformed installation state"
  [ "$before_bad_state" = "$(tree_digest "$SCOPED_TARGET")" ] \
    || fail "malformed installation state allowed export mutation"
  state_rejects "file=1234  scripts/bad.sh" 'short digest'
  state_rejects "file=$state_digest  scripts/../bad.sh" 'parent segment'
  state_rejects "file=$state_digest  /tmp/bad.sh" 'absolute path'
  state_rejects "file=$state_digest  .codex/hooks.json" 'excluded scope'
  state_rejects "$(sed -n '/^file=/{p;q;}' "$TMP/scoped-installation.orig")" 'duplicate path'
  ln -s "$TMP" "$SCOPED_TARGET/scripts/linked"
  state_rejects "file=$state_digest  scripts/linked/bad.sh" 'symlink component'
  rm "$SCOPED_TARGET/scripts/linked"
  cp "$TMP/scoped-installation.orig" "$SCOPED_TARGET/.agentic-flow-installation"
  printf 'file=%s  scripts/bad\000path.sh\n' "$state_digest" \
    >> "$SCOPED_TARGET/.agentic-flow-installation"
  ( # shellcheck disable=SC1091 # fixture library is created at runtime.
    . "$SOURCE_FIXTURE/scripts/lib/payload-apply.sh";
    payload_resolve_installation "$SCOPED_TARGET" "$SOURCE_FIXTURE/config/payload.tsv" ) \
    > "$TMP/state-nul.out" 2>&1 \
    && fail "installation state accepted a NUL path"
  grep -q 'line .*NUL byte' "$TMP/state-nul.out" \
    || fail "NUL path did not name its installation-state line"
  {
    printf 'version=1\nscope=core\n'
    state_n=0
    while [ "$state_n" -lt 2001 ]; do
      printf 'file=%s  scripts/extra-%04d.sh\n' "$state_digest" "$state_n"
      state_n=$((state_n + 1))
    done
  } > "$SCOPED_TARGET/.agentic-flow-installation"
  ( # shellcheck disable=SC1091 # fixture library is created at runtime.
    . "$SOURCE_FIXTURE/scripts/lib/payload-apply.sh";
    payload_resolve_installation "$SCOPED_TARGET" "$SOURCE_FIXTURE/config/payload.tsv" ) \
    > "$TMP/state-bound.out" 2>&1 \
    && fail "installation state accepted more than 2000 files"
  grep -q 'line 2003: more than 2000 files' "$TMP/state-bound.out" \
    || fail "over-bound installation state did not name its offending line"
  cp "$TMP/scoped-installation.orig" "$SCOPED_TARGET/.agentic-flow-installation"
  printf '%s\n' '# locally changed' >> "$SCOPED_TARGET/scripts/doctor.sh"
  (cd "$SCOPED_TARGET" && AGENTIC_SELFTEST=1 scripts/doctor.sh --scope repo --skip-make-check) \
    > "$TMP/scoped-doctor.out" 2>&1 || true
  grep -q 'installed file digest changed: scripts/doctor.sh' "$TMP/scoped-doctor.out" \
    || fail "doctor did not report recorded digest drift"
  grep -q 'their-deploy.sh' "$TMP/scoped-doctor.out" \
    && fail "doctor treated adopter-owned script as harness drift"
  cp "$SCOPED_TARGET/.agentic-flow-scopes-excluded" "$TMP/scoped-legacy.orig"
  : > "$SCOPED_TARGET/.agentic-flow-scopes-excluded"
  "$SOURCE_FIXTURE/scripts/export.sh" --exclude-scope=codex --exclude-scope=opencode \
    "$SCOPED_TARGET" > "$TMP/scope-conflict.out" 2>&1 \
    && fail "export accepted conflicting old and new scope state"
  grep -q 'conflicts' "$TMP/scope-conflict.out" \
    || fail "scope conflict did not identify the old/new state mismatch"
  cmp -s "$TMP/scoped-installation.orig" "$SCOPED_TARGET/.agentic-flow-installation" \
    || fail "scope conflict advanced installation state"
  cp "$TMP/scoped-legacy.orig" "$SCOPED_TARGET/.agentic-flow-scopes-excluded"

  CODEX_ONLY_TARGET="$TMP/codex-only-export"
  "$SOURCE_FIXTURE/scripts/export.sh" --exclude-scope=claude --exclude-scope=opencode \
    "$CODEX_ONLY_TARGET" >/dev/null
  assert_no_file "$CODEX_ONLY_TARGET/CLAUDE.md"
  assert_no_file "$CODEX_ONLY_TARGET/.opencode/agent/code-reviewer.md"
  (cd "$CODEX_ONLY_TARGET" && make check) > "$TMP/codex-only-check.out" 2>&1 \
    || { cat "$TMP/codex-only-check.out" >&2; fail "Codex-only export failed its active checks"; }
  rm "$CODEX_ONLY_TARGET/.codex/hooks.json"
  (cd "$CODEX_ONLY_TARGET" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo --skip-make-check) \
    > "$TMP/codex-only-missing.out" 2>&1 \
    && fail "doctor accepted a missing active Codex adapter"
  grep -q 'manifest destination: .codex/hooks.json' "$TMP/codex-only-missing.out" \
    || fail "doctor did not identify the missing active adapter"

  NO_CI_TARGET="$TMP/no-ci-export"
  "$SOURCE_FIXTURE/scripts/export.sh" --exclude-scope=codex --exclude-scope=opencode \
    --exclude-scope=ci "$NO_CI_TARGET" >/dev/null
  assert_file "$NO_CI_TARGET/METHODOLOGY.md"
  assert_file "$NO_CI_TARGET/docs/README.md"
  assert_no_file "$NO_CI_TARGET/templates/ci/ci.yml"
  (cd "$NO_CI_TARGET" && make check) > "$TMP/no-ci-check.out" 2>&1 \
    || { cat "$TMP/no-ci-check.out" >&2; fail "no-CI export failed its active checks"; }
  for required_scope in core docs; do
    "$SOURCE_FIXTURE/scripts/export.sh" "--exclude-scope=$required_scope" \
      "$TMP/rejected-$required_scope" > "$TMP/rejected-$required_scope.out" 2>&1 \
      && fail "export excluded required $required_scope scope"
    assert_no_file "$TMP/rejected-$required_scope"
  done

  printf '%s\n' unresolved > "$SOURCE_FIXTURE/CLAUDE.md.agentic-new"
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check) >/dev/null 2>&1 \
    && fail "doctor accepted an unresolved scaffold merge candidate"
  rm -f "$SOURCE_FIXTURE/CLAUDE.md.agentic-new"

  # Bare (unguarded) calls here would let doctor.sh's own exit status kill this whole
  # script under `set -e` the moment an optional env tool (gh/gitleaks/git-claude/
  # git-codex) is missing from PATH — which is exactly true of this project's own CI
  # runner by design (see the "app" job's gotchas: it deliberately never installs
  # gitleaks/git-claude/git-codex). The point of this assertion is that `--scope all`
  # and the default agree with EACH OTHER, not that either happens to exit 0 on this
  # machine, so capture both outcomes explicitly instead of letting either escape.
  default_status=0
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check) \
    > "$TMP/doctor-default.out" 2>&1 || default_status=$?
  scope_all_status=0
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope all) \
    > "$TMP/doctor-scope-all.out" 2>&1 || scope_all_status=$?
  cmp -s "$TMP/doctor-default.out" "$TMP/doctor-scope-all.out" \
    || fail "doctor --scope all output differed from the default all-scope run"
  [ "$default_status" -eq "$scope_all_status" ] \
    || fail "doctor --scope all exit status ($scope_all_status) differed from the default ($default_status)"

  STRIPPED_BIN=$(path_without_tools "$TMP/stripped-bin" gitleaks git-claude git-codex gh shellcheck)
  STRIPPED_PATH="$STRIPPED_BIN"
  PATH="$STRIPPED_PATH" command -v git >/dev/null 2>&1 \
    || fail "stripped PATH accidentally removed ordinary git"
  for removed_tool in gitleaks git-claude git-codex gh shellcheck; do
    PATH="$STRIPPED_PATH" command -v "$removed_tool" >/dev/null 2>&1 \
      && fail "stripped PATH still contains $removed_tool"
  done
  (cd "$SOURCE_FIXTURE" && PATH="$STRIPPED_PATH" AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo) \
    > "$TMP/doctor-repo-stripped.out" 2>&1 \
    || { cat "$TMP/doctor-repo-stripped.out" >&2; fail "repo-scope doctor failed on stripped PATH"; }
  grep -q "scope: repo" "$TMP/doctor-repo-stripped.out" \
    || fail "repo-scope doctor did not print its active scope"
  (cd "$SOURCE_FIXTURE" && PATH="$STRIPPED_PATH" AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope env) \
    > "$TMP/doctor-env-stripped.out" 2>&1 \
    && fail "env-scope doctor passed on stripped PATH without env tools"
  grep -q "scope: env" "$TMP/doctor-env-stripped.out" \
    || fail "env-scope doctor did not print its active scope"
  # shellcheck disable=SC2015 # Each conjunction is a single test assertion.
  init_walk_scenarios() (
    local target log="$TMP/init-walk.log" path accepted resumed_target
    local claude=$'Merge candidate: CLAUDE.md\r\n' makefile=$'Merge candidate: Makefile\r\n'
    local agents=$'Merge candidate: AGENTS.md\r\n' ci=$'Merge candidate: templates/ci/ci.yml\r\n'
    local policy=$'Merge candidate: .agentic-flow-review-policy\r\n'
    local menu='[k]eep mine' claude_only='Claude-only mode'
    local setup_scope='Station assignment scope' setup_hint='run scripts/agentic-flow setup in a terminal'
    local -a init_args

    # Reserve time for the export, candidate walk, adoption report and setup in one PTY.
    export AGENTIC_SELFTEST=1 PTY_ANSWER_TIMEOUT=90

    init_fixture() {
      target="$TMP/init-$1"
      mkdir -p "$target"
      target=$(cd "$target" && pwd -P)
      git -C "$target" init -q
      init_args=("$SOURCE_FIXTURE/scripts/init.sh" "$target" --owner-login wabkebab --name walk-proj --stack node)
    }
    init_terminal() {
      pty_answers env "PATH=$STRIPPED_PATH" "${init_args[@]}" "$@" > "$log" 2>&1 \
        || { cat "$log" >&2; fail 'interactive init did not finish'; }
    }
    init_yes() {
      PATH="$STRIPPED_PATH" "${init_args[@]}" --yes > "$log" 2>&1 \
        || { cat "$log" >&2; fail 'non-interactive init did not finish'; }
    }
    init_pending() {
      assert_file "$target/.agentic-flow-candidate-version"
      assert_no_file "$target/.agentic-flow-version"
      assert_no_file "$target/.agentic-flow-installation"
    }
    init_promoted() {
      assert_file "$target/.agentic-flow-version"
      assert_file "$target/.agentic-flow-installation"
      assert_no_file "$target/.agentic-flow-candidate-version"
      assert_no_file "$target/.agentic-flow-stack-candidate"
      grep -Fxq node "$target/.agentic-flow-stack" || fail 'init did not promote the chosen stack'
      [ -z "$(find "$target" -type f -name '*.agentic-new*' -print -quit)" ] \
        || fail 'init promotion left a merge candidate'
    }

    # A failed installation-record write after the last keep must leave the version pending.
    init_fixture record-failure
    init_args+=(--claude-only)
    printf '# Local guidance\n' > "$target/CLAUDE.md"
    mkdir "$TMP/init-record-fail-bin"
    cat > "$TMP/init-record-fail-bin/mktemp" <<'SH'
#!/usr/bin/env bash
case "$1" in
  "$INIT_RECORD_FAIL_ROOT"/.agentic-flow-installation.*)
    echo 'fixture: installation record destination is unwritable' >&2
    exit 1 ;;
esac
exec "$INIT_RECORD_MKTEMP" "$@"
SH
    chmod +x "$TMP/init-record-fail-bin/mktemp"
    if pty_answers env "INIT_RECORD_MKTEMP=$(command -v mktemp)" "INIT_RECORD_FAIL_ROOT=$target" \
      "PATH=$TMP/init-record-fail-bin:$STRIPPED_PATH" "${init_args[@]}" \
      -- "$claude" k > "$log" 2>&1; then
      fail 'init succeeded despite a failed installation record write'
    fi
    grep -Fq 'fixture: installation record destination is unwritable' "$log" \
      || { tail -n 30 "$log" >&2; fail 'init did not reach the installation record write after keep'; }
    init_pending
    assert_no_file "$target/CLAUDE.md.agentic-new"

    init_fixture keep
    printf '# Local guidance\n' > "$target/CLAUDE.md"
    cat "$SOURCE_FIXTURE/templates/harness/Makefile" > "$target/Makefile"
    "$SOURCE_FIXTURE/scripts/render-stack-profile.sh" node "$target/Makefile"
    kept_makefile_sum=$(cksum < "$target/Makefile")
    init_terminal -- "$claude_only" n "$claude" k "$makefile" k "$setup_scope" '' \
      'executor CLI (' manual 'reviewer CLI (' manual 'review.max_bounces —' '' \
      'review.block_at —' '' 'andon.station-infrastructure —' '' 'ship.push —' '' 'ship.merge —' '' \
      'Run the station probes now?' n
    init_promoted
    grep -Fq 'Equivalent commands (run from' "$log" &&
      git -C "$target" show :.agentic-flow-roles | grep -Fq $'reviewer\tmanual\t' ||
      fail 'interactive init did not complete setup after promoting the adoption'
    grep -Fxq '# Local guidance' "$target/CLAUDE.md" &&
      [ "$(cksum < "$target/Makefile")" = "$kept_makefile_sum" ] || fail 'init keep changed existing contracts'
    (
      # shellcheck disable=SC1091 # Use the manifest's expanded destinations.
      . "$SOURCE_FIXTURE/scripts/lib/payload-apply.sh"
      payload_destination_files "$SOURCE_FIXTURE" | LC_ALL=C sort
    ) > "$TMP/init-expected-paths"
    sed -n 's/^file=[^ ]*  //p' "$target/.agentic-flow-installation" | LC_ALL=C sort \
      | cmp -s - "$TMP/init-expected-paths" || fail 'init installation record omitted active payload paths'
    (cd "$target" && scripts/doctor.sh --check --scope repo --skip-make-check) \
      > "$log" 2>&1 || { cat "$log" >&2; fail 'doctor did not accept the promoted adoption'; }
    grep -Fq 'no unresolved scaffold merge candidates' "$log" \
      || fail 'doctor did not confirm the settled adoption'

    # Defer all rendered paths, then take the current offers on a Claude-only rerun.
    init_fixture render-resume
    init_args+=(--claude-only)
    mkdir -p "$target/templates/ci"
    for path in CLAUDE.md AGENTS.md Makefile templates/ci/ci.yml; do
      printf '# Local %s\n' "$path" > "$target/$path"
    done
    printf 'owner=other-owner\n' > "$target/.agentic-flow-review-policy"
    init_terminal -- "$policy" d "$agents" d "$claude" d "$makefile" d "$ci" d "$setup_scope" $'\004'
    init_pending
    assert_file "$target/.agentic-flow-stack-candidate"
    printf '# Stale candidate\n' >> "$target/CLAUDE.md.agentic-new"
    init_terminal -- "$policy" t "$agents" t "$claude" t "$makefile" t "$ci" t "$setup_scope" $'\004'
    init_promoted
    if grep -Eq "$TOKEN_RE|Stale candidate" "$target/CLAUDE.md" "$target/AGENTS.md" "$log"; then
      fail 'init showed or took a stale or unrendered guidance candidate'
    fi
    for path in CLAUDE.md AGENTS.md; do
      grep -Fq "— walk-proj" "$target/$path" &&
        grep -Fq 'This project opts out of the default two-agent split' "$target/$path" \
        || fail "init did not render the project name and Claude-only block in $path"
    done
    cat "$SOURCE_FIXTURE/templates/harness/Makefile" > "$TMP/init-expected-makefile"
    cat "$SOURCE_FIXTURE/templates/ci/ci.yml" > "$TMP/init-expected-ci"
    "$SOURCE_FIXTURE/scripts/render-stack-profile.sh" node "$TMP/init-expected-makefile" --ci "$TMP/init-expected-ci"
    cmp -s "$TMP/init-expected-makefile" "$target/Makefile" &&
      cmp -s "$TMP/init-expected-ci" "$target/templates/ci/ci.yml" \
      || fail 'init did not take the rendered stack candidates'
    grep -Fxq 'owner=wabkebab' "$target/.agentic-flow-review-policy" &&
      grep -Fxq 'reviewer=wabkebab' "$target/.agentic-flow-review-policy" \
      || fail 'init did not render the review policy owner'
    printf 'codex\nopencode\n' | cmp -s - "$target/.agentic-flow-scopes-excluded" \
      || fail 'Claude-only promotion did not record its exclusions'
    if grep -Eq '^scope=(codex|opencode)$|  \.(codex|opencode)/|  \.agents/skills/(create-tags|plan-to-issues)/' \
      "$target/.agentic-flow-installation"; then
      fail 'Claude-only promotion recorded an excluded adapter'
    fi

    init_fixture mixed
    printf '# Local guidance\n' > "$target/CLAUDE.md"
    printf '# Local recipes\n' > "$target/Makefile"
    init_terminal -- "$claude_only" n "$claude" k "$makefile" d "$setup_scope" $'\004'
    init_pending
    accepted=$(grep -E '^accepted=.+  CLAUDE.md$' "$target/.agentic-flow-upstream")
    init_terminal -- "$claude_only" n "$makefile" t "$setup_scope" $'\004'
    init_promoted
    grep -Fxq "$accepted" "$target/.agentic-flow-upstream" || fail 'rerun lost the earlier keep'
    if grep -Eq 'Merge candidate: CLAUDE.md' "$log" ||
      grep -Eq '^offered=.+  CLAUDE.md$' "$target/.agentic-flow-upstream"; then
      fail 'rerun offered an acknowledged path again'
    fi

    init_fixture stuck
    printf '# Local guidance\n' > "$target/CLAUDE.md"
    printf '# Local agents\n' > "$target/AGENTS.md"
    "$SOURCE_FIXTURE/scripts/export.sh" "$target" > "$log"
    init_pending
    assert_file "$target/CLAUDE.md.agentic-new"
    assert_file "$target/AGENTS.md.agentic-new"
    printf '# Merged guidance\n' >> "$target/CLAUDE.md"
    # A previous run may have a pending profile even if the target needs a fresh Makefile.
    printf 'generic\n' > "$target/.agentic-flow-stack-candidate"
    rm "$target/Makefile"
    rm "$target/CLAUDE.md.agentic-new" "$target/AGENTS.md.agentic-new"
    init_yes
    init_promoted
    grep -Fq "$setup_hint" "$log" || fail 'non-terminal init omitted the setup hint'
    grep -Fxq '# Merged guidance' "$target/CLAUDE.md" &&
      grep -Fxq '# Local agents' "$target/AGENTS.md" \
      || fail 'init changed files whose candidates were deleted by hand'
    cat "$SOURCE_FIXTURE/templates/harness/CLAUDE.md" > "$TMP/init-upstream-original"
    printf '# Changed upstream guidance\n' >> "$SOURCE_FIXTURE/templates/harness/CLAUDE.md"
    for resumed_target in "$target" "$TMP/init-mixed"; do
      "$SOURCE_FIXTURE/scripts/export.sh" "$resumed_target" > "$log"
      grep -Fxq '# Changed upstream guidance' "$resumed_target/CLAUDE.md.agentic-new" \
        || fail 'export did not offer changed upstream after acceptance'
    done
    cat "$TMP/init-upstream-original" > "$SOURCE_FIXTURE/templates/harness/CLAUDE.md"

    init_fixture interrupted-take
    mkdir -p "$target/scripts"
    printf '#!/usr/bin/env bash\n# Local doctor\n' > "$target/scripts/doctor.sh"
    chmod +x "$target/scripts/doctor.sh"
    init_terminal --yes --
    init_pending
    if grep -Fq "$menu" "$log"; then fail 'terminal init --yes opened the walk'; fi
    if grep -Fq "$setup_scope" "$log"; then fail 'terminal init --yes opened setup'; fi
    grep -Fq "$setup_hint" "$log" || fail 'terminal init --yes omitted the setup hint'
    cat "$target/scripts/doctor.sh.agentic-new" > "$target/scripts/doctor.sh"
    init_yes
    init_pending
    assert_file "$target/scripts/doctor.sh.agentic-new"
    init_terminal -- "$claude_only" n 'Merge candidate: scripts/doctor.sh' k "$setup_scope" $'\004'
    init_promoted

    init_fixture guard-files
    mkdir -p "$target/.claude" "$target/.codex"
    printf '{}\n' > "$target/.claude/settings.json"
    printf '{}\n' > "$target/.codex/hooks.json"
    init_terminal -- "$claude_only" n "$setup_scope" $'\004'
    init_pending
    for path in .claude/settings.json .codex/hooks.json; do
      grep -Fq "merge by hand: $path" "$log" || fail "init did not require a hand merge of $path"
      printf '{}\n' | cmp -s - "$target/$path" || fail "init modified guard registration $path"
      cat "$target/$path.agentic-new" > "$target/$path"
      rm "$target/$path.agentic-new"
    done
    if grep -Fq "$menu" "$log"; then fail 'init prompted for a hand-only guard registration'; fi
    init_terminal -- "$claude_only" n "$setup_scope" $'\004'
    init_promoted

    target="$TMP/init-outside-git"
    init_args=("$SOURCE_FIXTURE/scripts/init.sh" "$target" --owner-login wabkebab --name walk-proj --stack node)
    init_terminal -- "$claude_only" n 'Initialize git repo' n
    grep -Fq "After git init and adding a GitHub origin, $setup_hint" "$log" ||
      fail 'init outside Git omitted the setup hint'
    assert_no_file "$target/.agentic-flow-roles"

    init_fixture nested-parent
    target="$target/child"
    init_args=("$SOURCE_FIXTURE/scripts/init.sh" "$target" --owner-login wabkebab --name walk-proj --stack node)
    mkdir "$target"
    init_terminal -- "$claude_only" n
    grep -Fq 'setup supports only a Git top-level adoption; use roles set and config set' "$log" ||
      fail 'nested init omitted its setup hint'
    assert_no_file "$target/.agentic-flow-roles"
  )
  init_walk_scenarios

  DOC_LEAK_SENTINEL="$SOURCE_FIXTURE/docs/inprogress/self-test-export-leak.md"
  TARGET="$TMP/target"
  printf '%s\n' "# self-test export leak sentinel" > "$DOC_LEAK_SENTINEL"
  printf '%s\n' "# self-test root sentinel" >> "$SOURCE_FIXTURE/CLAUDE.md"
  # Scenario 1. The adopter already has an identical untracked keep file.
  mkdir -p "$TARGET/docs/done"
  cp "$SOURCE_FIXTURE/docs/done/.gitkeep" "$TARGET/docs/done/.gitkeep"
  fresh_export "$SOURCE_FIXTURE" "$TARGET"
  # Mirrors export.sh's own semver+SHA computation exactly — see the comment there.
  expected_semver=$(sed -n '1p' "$ROOT/VERSION" 2>/dev/null || true)
  [ -n "$expected_semver" ] || expected_semver="0.0.0"
  expected_sha=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || printf '%s\n' unknown)
  expected_version="$expected_semver+$expected_sha"
  expected_origin=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)

  assert_file "$TARGET/METHODOLOGY.md"
  assert_file "$TARGET/ADOPTION.md"
  assert_exported_harness_file "$TARGET/CLAUDE.md" "# CLAUDE.md — $PROJECT_TOKEN"
  assert_exported_harness_file "$TARGET/AGENTS.md" "# AGENTS.md — $PROJECT_TOKEN"
  assert_exported_harness_file "$TARGET/Makefile" "# Stack profile — the ONE place this project's build/test/run commands live."
  assert_file "$TARGET/.claude/settings.json"
  assert_file "$TARGET/.codex/hooks.json"
  assert_file "$TARGET/.agents/skills/plan-to-issues/SKILL.md"
  assert_file "$TARGET/config/payload.tsv"
  assert_file "$TARGET/config/workflow.tsv"
  assert_file "$TARGET/scripts/lib/workflow.sh"
  # shellcheck disable=SC1091
  ( . "$TARGET/scripts/lib/workflow.sh"; workflow_load "$TARGET" ) \
    || fail 'exported workflow did not validate'
  assert_file "$TARGET/.agentic-flow-review-policy"
  cmp "$ROOT/templates/harness/.agentic-flow-review-policy" "$TARGET/.agentic-flow-review-policy" \
    || fail 'export changed the default review policy'
  assert_file "$TARGET/scripts/plan-to-issues.sh"
  assert_file "$TARGET/scripts/doctor.sh"
  assert_file "$TARGET/scripts/lib/payload-apply.sh"
  assert_file "$TARGET/scripts/render-stack-profile.sh"
  assert_file "$TARGET/profiles/generic.tsv"
  assert_file "$TARGET/profiles/node.tsv"
  assert_file "$TARGET/profiles/python.tsv"
  assert_file "$TARGET/profiles/go.tsv"
  assert_file "$TARGET/profiles/rust.tsv"
  assert_file "$TARGET/docs/README.md"
  assert_file "$TARGET/docs/templates/feature-analysis.md"
  assert_file "$TARGET/docs/accepted_risks.md"
  assert_file "$TARGET/templates/ci/ci.yml"
  assert_file "$TARGET/templates/ci/deploy.yml"
  assert_file "$TARGET/templates/ci/release-native.yml"
  assert_file "$TARGET/templates/ci/README.md"
  # CI templates ship inert: adopting the harness must never activate a workflow —
  # least of all deploy.yml or a release workflow with `contents: write` — behind the
  # adopter's back.
  assert_no_file "$TARGET/.github/workflows/ci.yml"
  assert_no_file "$TARGET/.github/workflows/deploy.yml"
  assert_no_file "$TARGET/.github/workflows/release-native.yml"
  assert_no_file "$TARGET/.github"
  # Every job in ci-gate's needs must also be asserted in its result loop, or the gate
  # reports green for a job nothing checked.
  assert_ci_gate_needs_asserted "$TARGET/templates/ci/ci.yml"
  assert_file "$TARGET/docs/backlog/.gitkeep"
  assert_file "$TARGET/docs/inprogress/.gitkeep"
  assert_file "$TARGET/docs/done/.gitkeep"
  assert_file "$TARGET/docs/done/security/.gitkeep"
  assert_file "$TARGET/.agentic-flow-version"
  grep -qx "$expected_version" "$TARGET/.agentic-flow-version" \
    || fail "export version stamp did not match source HEAD"
  exported_claude=$(shasum -a 256 "$SOURCE_FIXTURE/templates/harness/CLAUDE.md" | cut -d ' ' -f 1)
  grep -Fxq "accepted=$exported_claude  CLAUDE.md" "$TARGET/.agentic-flow-upstream" \
    || fail 'export did not record the installed upstream hash'
  ownership="$TARGET/.agentic-flow-ownership"
  if ! grep -Fxq 'version=1' "$ownership" || ! grep -Fxq 'origin=export' "$ownership" ||
    ! grep -Fxq "created=$exported_claude  CLAUDE.md" "$ownership" ||
    grep -Eq '^created=.*  docs/done/\.gitkeep$' "$ownership"; then
    fail 'fresh export did not distinguish created paths from identical adopter files'
  fi
  if [ -n "$expected_origin" ]; then
    assert_file "$TARGET/.agentic-flow-source"
    grep -qx "origin $expected_origin" "$TARGET/.agentic-flow-source" \
      || fail "export did not record the source origin"
    grep -qx "ref main" "$TARGET/.agentic-flow-source" \
      || fail "export did not record the default source ref"
  else
    assert_no_file "$TARGET/.agentic-flow-source"
  fi
  # VERSION is this repo's own maintainer-facing semver source; not in the manifest, so
  # nothing copies it. Only the computed semver+SHA stamp reaches a target.
  assert_no_file "$TARGET/VERSION"
  grep -q "$PROJECT_TOKEN" "$TARGET/CLAUDE.md" \
    || fail "exported CLAUDE.md did not come from the tokenized harness template"
  if grep -q "# self-test root sentinel" "$TARGET/CLAUDE.md"; then
    fail "exported CLAUDE.md came from the repo root instead of templates/harness"
  fi
  assert_no_file "$TARGET/docs/inprogress/feature-init-and-template-split.md"
  assert_no_file "$TARGET/docs/inprogress/self-test-export-leak.md"
  assert_no_file "$TARGET/scripts/export.sh"
  assert_no_file "$TARGET/scripts/init.sh"
  # shellcheck disable=SC1091 # The target is generated during this fixture.
  (cd "$TARGET" && . scripts/lib/payload-apply.sh && . scripts/lib/payload-apply.sh) \
    || fail "payload apply library was not safe to source twice"
  # templates/harness holds the pristine forms, which export to project-root destinations
  # (CLAUDE.md, AGENTS.md, Makefile) — never to templates/harness in the target. So the whole
  # subtree must be absent, which also keeps its maintainer-only README out of adopters.
  # Deliberately NOT derived from the manifest's source-only rows: a derived check stops
  # looking the moment someone flips a disposition to `export`, and passes. Stating the
  # invariant here makes that flip fail instead.
  assert_no_file "$TARGET/templates/harness/README.md"
  assert_no_file "$TARGET/templates/harness"

  (cd "$TARGET" && scripts/docs-index.sh --check) >/dev/null

  # A logging wrapper rejects a nested full run immediately: ordinary export checks
  # must use fast mode, while ship-gate owns exported full coverage.
  mv "$TARGET/scripts/self-test.sh" "$TARGET/scripts/self-test.sh.original"
  cat > "$TARGET/scripts/self-test.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$0.calls"
for arg in "$@"; do
  [ "$arg" != --full ] || { echo 'nested --full marker' >&2; exit 91; }
done
exec bash "$0.original" "$@"
SH
  chmod +x "$TARGET/scripts/self-test.sh"

  # A fresh export must start green: its `make check` may not depend on scaffold-only
  # files (regression: `bash -n scripts/export.sh` turned every fresh adoption red and
  # made the Stop gate block from turn one).
  (cd "$TARGET" && make check) >"$TMP/target-check.log" 2>&1 \
    || { cat "$TMP/target-check.log" >&2; fail "make check failed in a fresh export"; }
  (cd "$TARGET" && PATH="$STRIPPED_PATH" make check) > "$TMP/target-check-stripped.log" 2>&1 \
    || { cat "$TMP/target-check-stripped.log" >&2; fail "make check failed in a fresh export on stripped PATH"; }
  # Everyday tests keep exported fast coverage; ship-gate and CI run its full suite.
  (cd "$TARGET" && AGENTIC_MEASURE_EVENTS='' scripts/self-test.sh --fast) \
    > "$TMP/target-fast.log" 2>&1 \
    || { cat "$TMP/target-fast.log" >&2; fail "fast self-test failed in a fresh export"; }

  grep -qx -- '--fast' "$TARGET/scripts/self-test.sh.calls" \
    || fail 'export checks did not run the exported fast suite'
  if grep -q -- '--full' "$TARGET/scripts/self-test.sh.calls"; then
    fail 'everyday export checks invoked the nested --full marker'
  fi
  mv "$TARGET/scripts/self-test.sh.original" "$TARGET/scripts/self-test.sh"
  rm "$TARGET/scripts/self-test.sh.calls"

  printf '%s\n' "# local edits" >> "$TARGET/CLAUDE.md"
  printf 'origin https://example.invalid/fork.git\nref v1.2.3\n' > "$TARGET/.agentic-flow-source"
  "$SOURCE_FIXTURE/scripts/export.sh" "$TARGET" >/dev/null
  assert_no_file "$TARGET/CLAUDE.md.agentic-new"
  assert_no_file "$TARGET/.agentic-flow-candidate-version"
  grep -Fxq "accepted=$exported_claude  CLAUDE.md" "$TARGET/.agentic-flow-upstream" \
    || fail 're-export lost the accepted hash for unchanged upstream'

  # Simulate an older installed scaffold so a conflict can prove that invoking a newer
  # exporter does not falsely promote the active version.
  printf '%s\n' older-source > "$TARGET/.agentic-flow-version"
  printf '%s\n' "# first candidate content" >> "$SOURCE_FIXTURE/templates/harness/CLAUDE.md"
  offered_claude=$(shasum -a 256 "$SOURCE_FIXTURE/templates/harness/CLAUDE.md" | cut -d ' ' -f 1)
  "$SOURCE_FIXTURE/scripts/export.sh" "$TARGET" >/dev/null
  assert_file "$TARGET/CLAUDE.md.agentic-new"
  grep -Fxq "offered=$offered_claude  CLAUDE.md" "$TARGET/.agentic-flow-upstream" \
    || fail 'export did not record the candidate upstream hash'
  if ! grep -Fxq 'origin=export' "$ownership" ||
    ! grep -Fxq "created=$exported_claude  CLAUDE.md" "$ownership" ||
    ! grep -Fxq "candidate=$offered_claude  CLAUDE.md.agentic-new" "$ownership"; then
    fail 'pending export did not retain ownership and record its new candidate'
  fi
  grep -q "# local edits" "$TARGET/CLAUDE.md" || fail "export clobbered an existing file"
  grep -qx older-source "$TARGET/.agentic-flow-version" \
    || fail "export advanced installed version while merge conflicts remained"
  grep -qx "$expected_version" "$TARGET/.agentic-flow-candidate-version" \
    || fail "export did not record the pending candidate version"
  grep -qx "origin https://example.invalid/fork.git" "$TARGET/.agentic-flow-source" \
    || fail "re-export overwrote a hand-edited source origin"
  grep -qx "ref v1.2.3" "$TARGET/.agentic-flow-source" \
    || fail "re-export overwrote a tag-shaped source ref"

  cp "$TARGET/CLAUDE.md.agentic-new" "$TMP/first-candidate"
  printf '%s\n' "# second candidate content" >> "$SOURCE_FIXTURE/templates/harness/CLAUDE.md"
  "$SOURCE_FIXTURE/scripts/export.sh" "$TARGET" >/dev/null
  cmp -s "$TMP/first-candidate" "$TARGET/CLAUDE.md.agentic-new" \
    || fail "repeated export overwrote an existing merge candidate"
  second_candidate="$TARGET/CLAUDE.md.agentic-new.$expected_version"
  assert_file "$second_candidate"
  grep -q "# second candidate content" "$second_candidate" \
    || fail "versioned merge candidate does not contain the new source content"

  BAD_OWNERSHIP_TARGET="$TMP/malformed-ownership"
  mkdir -p "$BAD_OWNERSHIP_TARGET"
  printf 'adopter file\n' > "$BAD_OWNERSHIP_TARGET/CLAUDE.md"
  for malformed in key duplicate missing nul utf8 traversal overlong; do
    bad_record="$BAD_OWNERSHIP_TARGET/.agentic-flow-ownership"
    printf 'version=1\norigin=export\n' > "$bad_record"
    case "$malformed" in
      key) printf 'unknown=1\n' >> "$bad_record" ;;
      duplicate) printf 'origin=upgrade\n' >> "$bad_record" ;;
      missing) printf 'version=1\n' > "$bad_record" ;;
      nul) printf '\000' >> "$bad_record" ;;
      utf8) printf '\377' >> "$bad_record" ;;
      traversal) printf 'created=%s  ../outside\n' "$exported_claude" >> "$bad_record" ;;
      overlong) printf 'created=%s  %4100s\n' "$exported_claude" x >> "$bad_record" ;;
    esac
    before=$(tree_digest "$BAD_OWNERSHIP_TARGET")
    "$SOURCE_FIXTURE/scripts/export.sh" --force "$BAD_OWNERSHIP_TARGET" \
      > "$TMP/malformed-ownership.out" 2>&1 && fail "export accepted malformed ownership ($malformed)"
    grep -q '^error: .*\.agentic-flow-ownership' "$TMP/malformed-ownership.out" &&
      [ "$before" = "$(tree_digest "$BAD_OWNERSHIP_TARGET")" ] \
      || fail "export wrote before refusing malformed ownership ($malformed)"
  done

  rm "$DOC_LEAK_SENTINEL"
  (cd "$SOURCE_FIXTURE" && AGENTIC_SELFTEST=1 scripts/doctor.sh --check --scope repo) >"$TMP/doctor.log" 2>&1 \
    || { cat "$TMP/doctor.log" >&2; fail "doctor --check failed on the scaffold repo"; }

  NOPREK_BIN=$(path_without_tools "$TMP/noprek-bin" prek)
  PATH="$NOPREK_BIN" AGENTIC_SELFTEST=1 "$SOURCE_FIXTURE/scripts/doctor.sh" --check --scope repo \
    >"$TMP/doctor-noprek.log" 2>&1 && fail 'doctor passed without prek'
  grep -Fq 'install prek from https://prek.j178.dev' "$TMP/doctor-noprek.log" \
    || fail 'doctor did not name prek when it is missing'

  INIT_TARGET="$TMP/init-empty"
  PATH="$STRIPPED_PATH" "$ROOT/scripts/init.sh" "$INIT_TARGET" --owner-login wabkebab --name demo-proj --stack none --git-init --yes >"$TMP/init-empty.log" 2>&1 \
    || { cat "$TMP/init-empty.log" >&2; fail "init failed for an empty target"; }
  if grep -RE "$TOKEN_RE" "$INIT_TARGET" >/dev/null 2>&1; then
    grep -RE "$TOKEN_RE" "$INIT_TARGET" >&2 || true
    fail "init left unfilled template tokens in an empty target"
  fi
  grep -q "demo-proj" "$INIT_TARGET/CLAUDE.md" || fail "init did not stamp project name in CLAUDE.md"
  grep -q "demo-proj" "$INIT_TARGET/AGENTS.md" || fail "init did not stamp project name in AGENTS.md"
  assert_file "$INIT_TARGET/.agentic-flow-version"
  assert_file "$INIT_TARGET/.agentic-flow/config"
  cmp -s "$INIT_TARGET/.agentic-flow/config" "$ROOT/.agentic-flow/config" ||
    fail 'adoption did not generate the project config template'
  (cd "$TARGET" && scripts/doctor.sh --scope repo --skip-make-check) > "$TMP/doctor-config.out"
  grep -Fq 'info    .agentic-flow/config is absent' "$TMP/doctor-config.out" ||
    fail 'doctor did not report the missing project config as information'
  git -C "$INIT_TARGET" config --local --get core.hooksPath >/dev/null \
    && fail 'init set core.hooksPath instead of registering prek hooks'
  git_guard_prek_registered "$INIT_TARGET" || fail 'init did not register the prek Git hooks'
  git_guard_probe "$INIT_TARGET" || fail 'init did not configure a Git hook that blocks staged credentials'
  PATH="$NOPREK_BIN" "$ROOT/scripts/init.sh" "$TMP/init-noprek" --owner-login wabkebab --name demo-proj \
    --stack none --git-init --yes >"$TMP/init-noprek.log" 2>&1 \
    && fail 'init succeeded without prek'
  grep -Fq 'https://prek.j178.dev' "$TMP/init-noprek.log" \
    || fail 'init did not print the prek install instruction when prek is missing'
  [ ! -e "$TMP/init-noprek" ] || fail 'init wrote the target before it stopped for a missing prek'
  (cd "$INIT_TARGET" && make check) >"$TMP/init-empty-check.log" 2>&1 \
    || { cat "$TMP/init-empty-check.log" >&2; fail "make check failed in initialized target"; }

  INIT_EXISTING="$TMP/init-existing"
  mkdir -p "$INIT_EXISTING"
  printf '%s\n' "# Existing project guidance" > "$INIT_EXISTING/CLAUDE.md"
  PATH="$STRIPPED_PATH" "$ROOT/scripts/init.sh" "$INIT_EXISTING" --owner-login wabkebab --name demo-proj --stack none --yes >"$TMP/init-existing.log" 2>&1 \
    || { cat "$TMP/init-existing.log" >&2; fail "init failed for a target with existing CLAUDE.md"; }
  grep -qx "# Existing project guidance" "$INIT_EXISTING/CLAUDE.md" \
    || fail "init modified a pre-existing CLAUDE.md"
  assert_file "$INIT_EXISTING/CLAUDE.md.agentic-new"
  grep -q "demo-proj" "$INIT_EXISTING/CLAUDE.md.agentic-new" \
    || fail "init did not fill project name in CLAUDE.md.agentic-new"
  if grep -Eq "$TOKEN_RE" "$INIT_EXISTING/CLAUDE.md.agentic-new"; then
    fail "init left an unfilled token in CLAUDE.md.agentic-new"
  fi

  "$ROOT/scripts/init.sh" "$TMP/init-missing-name" --yes >"$TMP/init-missing.out" 2>"$TMP/init-missing.err" \
    && fail "init accepted --yes without --name"
  grep -q -- "--name is required" "$TMP/init-missing.err" \
    || fail "init missing-name error did not explain --name requirement"

  INIT_NONTty="$TMP/init-nontty"
  PATH="$STRIPPED_PATH" "$ROOT/scripts/init.sh" "$INIT_NONTty" --owner-login wabkebab --name pipe-proj --stack none < /dev/null >"$TMP/init-nontty.log" 2>&1 \
    || { cat "$TMP/init-nontty.log" >&2; fail "init non-TTY fallback failed"; }
  grep -q "pipe-proj" "$INIT_NONTty/CLAUDE.md" || fail "non-TTY init did not stamp project name"
  if grep -RE "$TOKEN_RE" "$INIT_NONTty" >/dev/null 2>&1; then
    fail "non-TTY init left unfilled template tokens"
  fi

  INIT_RUST="$TMP/init-rust"
  PATH="$STRIPPED_PATH" "$ROOT/scripts/init.sh" "$INIT_RUST" --owner-login wabkebab --name rust-proj --stack rust --yes >"$TMP/init-rust.log" 2>&1 \
    || { cat "$TMP/init-rust.log" >&2; fail "init failed for a rust target"; }
  assert_no_file "$INIT_RUST/.github/workflows/ci.yml"
  assert_no_file "$INIT_RUST/.github/workflows/deploy.yml"
  assert_no_file "$INIT_RUST/.github"
  grep -q 'Set up Cargo toolchain' "$INIT_RUST/templates/ci/ci.yml" \
    || fail "rust init did not render a Cargo runtime setup block"
  grep -q 'cargo fetch --locked' "$INIT_RUST/templates/ci/ci.yml" \
    || fail "rust init did not render a locked Cargo dependency step"
  for node_marker in setup-node 'node-version' 'npm '; do
    if grep -q "$node_marker" "$INIT_RUST/templates/ci/ci.yml"; then
      fail "rust init leaked Node runtime marker into rendered CI template: $node_marker"
    fi
  done
  ci_filter_step() {
    sed -n '/^      - name: Filter paths$/,/^  secrets-scan:$/p' "$1"
  }
  cmp -s <(ci_filter_step "$ROOT/templates/ci/ci.yml") <(ci_filter_step "$INIT_RUST/templates/ci/ci.yml") \
    || fail 'rust init rewrote the CI path filter'
  if grep -q 'Replace this block with your stack' "$INIT_RUST/templates/ci/ci.yml"; then
    fail "rust init left the runtime setup replacement marker in the rendered template"
  fi

  # Stack profiles are data, rendered by one implementation. Validate every shipped
  # profile without requiring its runtime or package manager to be installed.
  for profile in generic node python go rust; do
    profile_makefile="$TMP/Makefile.$profile"
    cp "$ROOT/templates/harness/Makefile" "$profile_makefile"
    "$ROOT/scripts/render-stack-profile.sh" "$profile" "$profile_makefile"
    if grep -q "TODO: define" "$profile_makefile"; then
      fail "$profile stack profile left placeholder Make targets"
    fi
    case "$profile" in
      generic) expected="No project build profile configured" ;;
      node) expected="npm run build" ;;
      python) expected="python3 -m build" ;;
      go) expected="go build ./..." ;;
      rust) expected="cargo build --locked" ;;
    esac
    grep -qF "$expected" "$profile_makefile" \
      || fail "$profile stack profile did not render its build command"

    profile_ci_root="$TMP/ci-root.$profile"
    mkdir -p "$profile_ci_root/templates/ci"
    profile_workflow="$profile_ci_root/templates/ci/ci.yml"
    cp "$ROOT/templates/ci/ci.yml" "$profile_workflow"
    "$ROOT/scripts/render-stack-profile.sh" "$profile" --ci "$profile_workflow"
    if grep -q 'Replace this block with your stack' "$profile_workflow" \
      || grep -q 'End runtime setup' "$profile_workflow"; then
      fail "$profile CI render left orphaned runtime setup marker comments"
    fi
    if grep -q '<MAJOR' "$profile_workflow"; then
      fail "$profile CI render left a runtime angle-bracket placeholder"
    fi
    cmp -s <(ci_filter_step "$ROOT/templates/ci/ci.yml") <(ci_filter_step "$profile_workflow") \
      || fail "$profile CI render rewrote the path filter"
    AGENTIC_PROJECT_ROOT="$profile_ci_root" "$ROOT/scripts/check-action-pins.sh" >/dev/null 2>&1 \
      || fail "$profile rendered CI workflow failed the action pin guard"

    case "$profile" in
      generic)
        for marker in setup-node 'node-version' 'npm ' cargo rustup 'go mod' python3; do
          if grep -q "$marker" "$profile_workflow"; then
            fail "generic CI render leaked runtime marker: $marker"
          fi
        done
        ;;
      node)
        grep -q 'setup-node' "$profile_workflow" \
          || fail "node CI render lacks setup-node"
        grep -q 'npm ci' "$profile_workflow" \
          || fail "node CI render lacks npm ci"
        grep -q 'node-version: 22' "$profile_workflow" \
          || fail "node CI render lacks a concrete node-version"
        for marker in cargo rustup 'go mod' python3; do
          if grep -q "$marker" "$profile_workflow"; then
            fail "node CI render leaked another runtime marker: $marker"
          fi
        done
        ;;
      python)
        grep -q 'python3 -m pip install --require-hashes' "$profile_workflow" \
          || fail "python CI render lacks locked dependency install"
        for marker in setup-node 'node-version' 'npm ' cargo rustup 'go mod'; do
          if grep -q "$marker" "$profile_workflow"; then
            fail "python CI render leaked another runtime marker: $marker"
          fi
        done
        ;;
      go)
        grep -q 'go mod download' "$profile_workflow" \
          || fail "go CI render lacks module download"
        for marker in setup-node 'node-version' 'npm ' cargo rustup python3; do
          if grep -q "$marker" "$profile_workflow"; then
            fail "go CI render leaked another runtime marker: $marker"
          fi
        done
        ;;
      rust)
        grep -q 'Set up Cargo toolchain' "$profile_workflow" \
          || fail "rust CI render lacks Cargo toolchain setup"
        grep -q 'cargo fetch --locked' "$profile_workflow" \
          || fail "rust CI render lacks locked Cargo dependency fetch"
        for marker in setup-node 'node-version' 'npm ' 'go mod' python3; do
          if grep -q "$marker" "$profile_workflow"; then
            fail "rust CI render leaked another runtime marker: $marker"
          fi
        done
        ;;
    esac
  done

  BAD_PROFILE="$SOURCE_FIXTURE/profiles/bad-ci.tsv"
  cp "$SOURCE_FIXTURE/profiles/generic.tsv" "$BAD_PROFILE"
  printf 'ci-setup\t      - name: Bad\tliteral tab\n' >> "$BAD_PROFILE"
  BAD_WORKFLOW="$TMP/bad-ci.yml"
  cp "$SOURCE_FIXTURE/templates/ci/ci.yml" "$BAD_WORKFLOW"
  "$SOURCE_FIXTURE/scripts/render-stack-profile.sh" bad-ci --ci "$BAD_WORKFLOW" >/dev/null 2>&1 \
    && fail "renderer accepted a ci-setup row containing a literal tab"

  # `make build` is the production assembly check and pipes dry-run output to /dev/null
  # into a temp dir it then deletes — so it would not notice a dry run that started
  # writing. Assert the promise in the flag's own name: it writes nothing.
  DRYRUN_TARGET="$TMP/dryrun-target"
  mkdir -p "$DRYRUN_TARGET"
  "$SOURCE_FIXTURE/scripts/export.sh" --dry-run "$DRYRUN_TARGET" >/dev/null \
    || fail "export --dry-run failed against an empty target"
  [ -z "$(find "$DRYRUN_TARGET" -mindepth 1 -print -quit)" ] \
    || fail "export --dry-run wrote into the target directory"

  # ...and does not clobber a target that already holds files.
  DRYRUN_EXISTING="$TMP/dryrun-existing"
  mkdir -p "$DRYRUN_EXISTING"
  printf 'sentinel\n' > "$DRYRUN_EXISTING/CLAUDE.md"
  "$SOURCE_FIXTURE/scripts/export.sh" --dry-run "$DRYRUN_EXISTING" >/dev/null \
    || fail "export --dry-run failed against a populated target"
  grep -qx 'sentinel' "$DRYRUN_EXISTING/CLAUDE.md" \
    || fail "export --dry-run overwrote an existing target file"
  [ "$(find "$DRYRUN_EXISTING" -mindepth 1 | wc -l | tr -d ' ')" -eq 1 ] \
    || fail "export --dry-run added files to a populated target"

  TAG_REF_TARGET="$TMP/tag-ref-target"
  AGENTIC_FLOW_SOURCE_REF=v1.2.3 "$SOURCE_FIXTURE/scripts/export.sh" "$TAG_REF_TARGET" >/dev/null \
    || fail "export failed with a tag-shaped source ref"
  if [ -n "$expected_origin" ]; then
    grep -qx "ref v1.2.3" "$TAG_REF_TARGET/.agentic-flow-source" \
      || fail "export did not preserve a tag-shaped ref as opaque data"
  fi

  NO_REMOTE_SOURCE="$TMP/no-remote-source"
  [ "$snapshot_digest" = "$(tree_digest "$SOURCE_SNAPSHOT")" ] \
    || fail 'export fixture mutated the shared source snapshot'
  link_snapshot_files "$NO_REMOTE_SOURCE"
  cmp -s "$NO_REMOTE_SOURCE/.claude/skills/create-tags/SKILL.md" \
    "$SOURCE_SNAPSHOT/.claude/skills/create-tags/SKILL.md" \
    || fail 'fixture mutation leaked into the no-remote source'
  NO_REMOTE_TARGET="$TMP/no-remote-target"
  "$NO_REMOTE_SOURCE/scripts/export.sh" "$NO_REMOTE_TARGET" > "$TMP/no-remote-export.out" \
    || fail "export failed from a source with no git remote"
  assert_no_file "$NO_REMOTE_TARGET/.agentic-flow-source"
  grep -q "source repo has no origin remote" "$TMP/no-remote-export.out" \
    || fail "export without remote did not explain why no source was recorded"
  [ "$snapshot_digest" = "$(tree_digest "$SOURCE_SNAPSHOT")" ] \
    || fail 'no-remote fixture mutated the shared source snapshot'
  (cd "$NO_REMOTE_TARGET" && scripts/doctor.sh --scope repo) > "$TMP/no-source-doctor.out" \
    || fail "doctor report failed for a stamped project with no source"
  grep -q "scaffold source not recorded" "$TMP/no-source-doctor.out" \
    || fail "doctor did not warn about a stamped project with no source"

  # Reuse the final pristine export rather than copy another project tree.
  perl "$NO_REMOTE_TARGET/scripts/lib/check-doc-links.pl" "$NO_REMOTE_TARGET" \
    || fail 'fresh export has broken documentation links'
  adopter_twin_build "$NO_REMOTE_TARGET"
  adopter_twin_check
  [ "$snapshot_digest" = "$(tree_digest "$SOURCE_SNAPSHOT")" ] \
    || fail 'adopter twin mutated the shared source snapshot'

fi
