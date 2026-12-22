#!/usr/bin/env bash
# doctor.sh — adoption checklist for a project using the agentic-flow scaffold.
#
# Usage:
#   scripts/doctor.sh                    report required-tool and scaffold gaps
#   scripts/doctor.sh --check            same report; exits non-zero when gaps are found
#   scripts/doctor.sh --scope repo|env|all
#       repo  portable repository invariants only — files, hook wiring, manifest,
#             merge candidates, Make targets, CI posture, docs index. Runs anywhere,
#             including a CI runner with no developer tooling installed.
#       env   workstation tooling only — required commands and the commit wrappers.
#       all   both (default; output is unchanged from before --scope existed).
#   scripts/doctor.sh --check --scope repo --skip-make-check
#       trust a caller that already ran the equivalent fast gate; repo scope only.
set -euo pipefail

CHECK=false
SCOPE=all
SKIP_MAKE_CHECK=false
while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK=true; shift ;;
    --skip-make-check) SKIP_MAKE_CHECK=true; shift ;;
    --scope)
      [ "$#" -ge 2 ] || { echo "error: --scope requires repo, env, or all" >&2; exit 2; }
      case "$2" in
        repo|env|all) SCOPE="$2" ;;
        *) echo "error: --scope requires repo, env, or all" >&2; exit 2 ;;
      esac
      shift 2
      ;;
    # Print the header block by shape, not by a hardcoded line range: the old `sed -n
    # '2,8p'` silently went stale when the usage text grew, leaking `set -euo pipefail`
    # into --help and omitting the flags added below it.
    -h|--help) awk 'NR==1 {next} /^#/ {print; next} {exit}' "$0"; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
if [ "$SKIP_MAKE_CHECK" = true ] && [ "$SCOPE" != repo ]; then
  echo "error: --skip-make-check is only valid with --scope repo" >&2
  exit 2
fi

# Resolve from this script, not the enclosing git worktree. A harness installed in a
# monorepo subdirectory owns that subdirectory; `git rev-parse --show-toplevel` would make
# doctor inspect the parent project instead.
case $0 in */*) self_dir=${0%/*} ;; *) self_dir=. ;; esac
ROOT=$(cd "$self_dir/.." && pwd -P)
failures=0
warnings=0
TOKEN_RE="$(printf '{%s[A-Z][A-Z0-9_]*}%s' '{' '}')"
PAYLOAD_LIB="$ROOT/scripts/lib/payload-apply.sh"
[ -f "$PAYLOAD_LIB" ] || { echo "error: payload library missing: $PAYLOAD_LIB" >&2; exit 1; }
# shellcheck disable=SC1090 # The library is resolved from this adopted project root.
. "$PAYLOAD_LIB"
# shellcheck source=scripts/lib/git-guards.sh
. "$ROOT/scripts/lib/git-guards.sh"
if [ -f "$ROOT/config/payload.tsv" ] && command -v payload_resolve_installation >/dev/null 2>&1; then
  payload_resolve_installation "$ROOT" "$ROOT/config/payload.tsv"
  payload_load_manifest "$ROOT/config/payload.tsv"
else
  PAYLOAD_ACTIVE_SCOPES="core claude codex opencode ci docs"
fi

ok() { printf 'ok      %s\n' "$*"; }
warn() { printf 'warning %s\n' "$*"; warnings=$((warnings + 1)); }
fail() { printf 'missing %s\n' "$*"; failures=$((failures + 1)); }

require_file() {
  if [ -f "$ROOT/$1" ]; then ok "$1"; else fail "$1"; fi
}

require_executable() {
  if [ -x "$ROOT/$1" ]; then ok "$1 executable"; else fail "$1 executable"; fi
}

require_tool() {
  if command -v "$1" >/dev/null 2>&1; then ok "tool: $1"; else fail "tool: $1"; fi
}

optional_tool() {
  if command -v "$1" >/dev/null 2>&1; then
    ok "optional tool: $1"
  else
    warn "optional tool not found: $1"
  fi
}

pretool_hook_wired() {
  local file="$1" script="$2"
  jq -e --arg script "$script" '
    [.hooks.PreToolUse[]?
      | select(.matcher == "Bash")
      | .hooks[]?
      | .command?
      | strings]
    | any(contains($script))
  ' "$file" >/dev/null 2>&1
}

# Codex does not export Claude's project-root variable, so every Codex hook command must
# resolve the repository root itself (#92). An unresolved path fails before the guard runs.
codex_hooks_portable() {
  local file="$1"
  jq -e '
    [.hooks[]?[]?.hooks[]?.command? | strings] as $cmds
    | ($cmds | length) > 0
      and ($cmds | all(contains("git rev-parse --show-toplevel")))
      and ($cmds | all(contains("CLAUDE_PROJECT_DIR") | not))
  ' "$file" >/dev/null 2>&1
}

stop_hook_wired() {
  local file="$1" event="$2"
  jq -e --arg event "$event" '
    .hooks[$event]?
    | type == "array" and
      any(.[]?.hooks[]?.command?; strings | contains("scripts/hooks/check-gate.sh"))
  ' "$file" >/dev/null 2>&1
}

real_make_target() {
  local target="$1"
  if ! grep -Eq "^${target}:" "$ROOT/Makefile" 2>/dev/null; then
    fail "Makefile target: $target"
    return
  fi
  if awk -v target="$target" '
    $0 ~ "^" target ":" {in_target=1; next}
    in_target && /^[[:alnum:]_.-]+:/ {exit}
    in_target && /TODO: define/ {found=1}
    END {exit found ? 0 : 1}
  ' "$ROOT/Makefile"; then
    fail "Makefile target still placeholder: $target"
  else
    ok "Makefile target wired: $target"
  fi
}

echo "agentic-flow adoption checklist"
echo "root: $ROOT"
[ "$SCOPE" = all ] || echo "scope: $SCOPE"
echo

if [ "$SCOPE" = env ] || [ "$SCOPE" = all ]; then
  require_tool bash
  require_tool make
  require_tool git
  require_tool jq
  require_tool perl
  require_tool gh
  require_tool shellcheck
  require_tool gitleaks
  if ! payload_has_word codex "$PAYLOAD_ACTIVE_SCOPES"; then
    ok "execution mode: Claude-only"
    payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES" && require_tool git-claude
    optional_tool git-codex
  else
    ok "execution mode: Claude + Codex"
    payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES" && require_tool git-claude
    require_tool git-codex
    if ! cmp -s "$ROOT/config/stations/command-policy.rules" "${CODEX_HOME:-$HOME/.codex}/rules/agentic-flow.rules"; then
      fail 'interactive Codex command policy missing or stale. Follow the installation command in ADOPTION.md'
    fi
  fi
fi

if [ "$SCOPE" = repo ] || [ "$SCOPE" = all ]; then
  [ "$SCOPE" = repo ] || echo
  require_file METHODOLOGY.md
  if [ -f "$ROOT/config/config-keys.tsv" ]; then
    # shellcheck source=scripts/lib/config.sh
    . "$ROOT/scripts/lib/config.sh"
    config_diagnose "$ROOT" || fail 'invalid project config'
  fi
  if [ -f "$ROOT/config/test-budgets.tsv" ]; then
    # shellcheck source=scripts/lib/budget.sh
    . "$ROOT/scripts/lib/budget.sh"
    budget_doctor "$ROOT" || fail 'could not report test budgets'
  fi
  require_file ADOPTION.md
  if payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES"; then require_file CLAUDE.md; fi
  require_file AGENTS.md
  require_file Makefile
  require_file config/payload.tsv
  if "$ROOT/scripts/render-command-policy.sh" --check; then
    ok "rendered command policy matches the policy and lifts tables"
  else
    fail "rendered command policy matches the policy and lifts tables"
  fi
  warn 'Claude and OpenCode native command-policy matching was not probed on the executor host. Use scripts/agentic-flow doctor --stations on an authenticated host.'
  require_file .agentic-flow-review-policy
  if payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES"; then require_file .claude/settings.json; fi
  if payload_has_word codex "$PAYLOAD_ACTIVE_SCOPES"; then
    require_file .codex/hooks.json
    require_file .agents/skills/plan-to-issues/SKILL.md
  fi
  require_file scripts/docs-index.sh
  require_file scripts/check-payload-manifest.sh
  require_file scripts/lifecycle-status.sh
  require_file scripts/agentic-flow
  require_file scripts/assurance.sh
  require_file scripts/render-stack-profile.sh
  require_file scripts/plan-to-issues.sh
  require_file scripts/doctor.sh
  require_file scripts/self-test.sh
  require_file scripts/lib/payload-apply.sh
  require_file scripts/hooks/check-gate.sh
  require_file scripts/hooks/block-git-add-all.sh
  require_file scripts/hooks/block-push.sh
  require_file scripts/hooks/scan-secrets.sh
  require_file scripts/lib/hook-command.sh
  if payload_has_word docs "$PAYLOAD_ACTIVE_SCOPES"; then
    require_file docs/README.md
    require_file docs/accepted_risks.md
  fi

  # The workflow used for evidence verification is a project policy, not a
  # selector supplied by a Feature document.
  if [ -f "$ROOT/scripts/lib/review-policy.sh" ]; then
    # shellcheck disable=SC1091 # The library is resolved from this adopted project root.
    . "$ROOT/scripts/lib/review-policy.sh"
    if read_review_policy "$ROOT" >/dev/null 2>&1; then
      ok "review policy valid: $REVIEW_WORKFLOW"
      if [ -n "$REVIEW_OWNER" ]; then ok "andon owner: $REVIEW_OWNER"; else warn "andon owner missing; set owner= before running the controller"; fi
    else
      fail "review policy valid"
    fi
  fi
  if [ -f "$ROOT/scripts/lib/workflow.sh" ]; then
    # shellcheck source=scripts/lib/workflow.sh
    . "$ROOT/scripts/lib/workflow.sh"
    if workflow_load "$ROOT" 2>/dev/null && [ "$WORKFLOW_DEPRECATED_BOUNCES" = true ]; then
      warn 'workflow.tsv predates policy pins; take the upgrade candidate'
    fi
  fi

  if [ -f "$ROOT/config/payload.tsv" ]; then
    manifest_failures=0
    while IFS= read -r destination; do
      if [ ! -e "$ROOT/$destination" ]; then
        fail "manifest destination: $destination"
        manifest_failures=$((manifest_failures + 1))
      fi
    done < <(payload_required_destinations "$ROOT/config/payload.tsv")
    if [ "$manifest_failures" -eq 0 ]; then
      ok "payload manifest destinations present"
    fi
  fi
  if [ "${PAYLOAD_STATE_PRESENT:-false}" = true ]; then
    state_i=0
    while [ "$state_i" -lt "${#PAYLOAD_STATE_FILES[@]}" ]; do
      state_path=${PAYLOAD_STATE_FILES[$state_i]}
      state_digest=${PAYLOAD_STATE_DIGESTS[$state_i]}
      if [ ! -f "$ROOT/$state_path" ]; then
        fail "installed file missing: $state_path"
      elif [ "$(payload_sha256 "$ROOT/$state_path")" != "$state_digest" ]; then
        fail "installed file digest changed: $state_path"
      fi
      state_i=$((state_i + 1))
    done
  fi

  candidate_files=$(find "$ROOT" -type f -name '*.agentic-new*' -print 2>/dev/null | head -20)
  if [ -n "$candidate_files" ]; then
    fail "unresolved scaffold merge candidates:"
    printf '%s\n' "$candidate_files" | sed "s|^$ROOT/|        |"
  else
    ok "no unresolved scaffold merge candidates"
  fi

  token_inputs=( "$ROOT/AGENTS.md" )
  if payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES"; then token_inputs+=( "$ROOT/CLAUDE.md" ); fi
  if grep -Eq "$TOKEN_RE" "${token_inputs[@]}" 2>/dev/null; then
    fail "unfilled template tokens in CLAUDE.md or AGENTS.md"
  else
    ok "CLAUDE.md and AGENTS.md tokens filled"
  fi

  # Stamp is `<semver>+<sha>` (semver build-metadata syntax): semver is the human-facing
  # release, bumped deliberately in VERSION on a contract change; sha pins the exact commit
  # for tooling that needs it. Split it back apart for the report; tolerate a bare sha from
  # a pre-semver stamp so an old adoption doesn't suddenly warn on nothing new.
  if [ -f "$ROOT/.agentic-flow-version" ]; then
    version=$(sed -n '1p' "$ROOT/.agentic-flow-version")
    case "$version" in
      *+*) ok "scaffold version: ${version%%+*} (commit ${version#*+})" ;;
      *)   ok "scaffold version: $version" ;;
    esac
    if [ -f "$ROOT/.agentic-flow-source" ]; then
      source_origin=$(sed -n '1s/^origin[[:space:]]*//p' "$ROOT/.agentic-flow-source")
      source_ref=$(sed -n '2s/^ref[[:space:]]*//p' "$ROOT/.agentic-flow-source")
      if [ -n "$source_origin" ] && [ -n "$source_ref" ]; then
        ok "scaffold source: $source_origin (ref $source_ref)"
      else
        fail "scaffold source malformed: .agentic-flow-source"
      fi
    else
      warn "scaffold source not recorded: .agentic-flow-source"
    fi
  else
    warn "scaffold version stamp not found: .agentic-flow-version"
  fi
  if [ -f "$ROOT/.agentic-flow-candidate-version" ]; then
    candidate_version=$(sed -n '1p' "$ROOT/.agentic-flow-candidate-version")
    case "$candidate_version" in
      *+*) warn "scaffold update pending merge: ${candidate_version%%+*} (commit ${candidate_version#*+})" ;;
      *)   warn "scaffold update pending merge: $candidate_version" ;;
    esac
  fi
  if [ -f "$ROOT/.agentic-flow-stack" ]; then
    stack_profile=$(sed -n '1p' "$ROOT/.agentic-flow-stack")
    if [ -f "$ROOT/profiles/$stack_profile.tsv" ]; then
      ok "stack profile: $stack_profile"
      if [ "$stack_profile" = generic ]; then
        warn "generic stack profile validates the harness only; customize project recipes"
      fi
    else
      fail "unknown stack profile: $stack_profile"
    fi
  else
    warn "stack profile stamp not found: .agentic-flow-stack"
  fi
  if [ -f "$ROOT/.agentic-flow-stack-candidate" ]; then
    candidate_stack=$(sed -n '1p' "$ROOT/.agentic-flow-stack-candidate")
    warn "stack profile pending Makefile merge: $candidate_stack"
  fi
  if [ -x "$ROOT/scripts/assurance.sh" ]; then
    if "$ROOT/scripts/assurance.sh" --check >/dev/null 2>&1; then
      assurance_status=$("$ROOT/scripts/assurance.sh" status)
      ok "assurance baseline: $assurance_status"
      [ -e "$ROOT/.agentic-flow-assurance" ] \
        || warn "legacy assurance state absent; Standard is the default"
    else
      fail "invalid assurance state or audit record"
    fi
  fi

  require_executable scripts/docs-index.sh
  require_executable scripts/check-payload-manifest.sh
  require_executable scripts/lifecycle-status.sh
  require_executable scripts/agentic-flow
  require_executable scripts/assurance.sh
  require_executable scripts/render-stack-profile.sh
  require_executable scripts/plan-to-issues.sh
  require_executable scripts/doctor.sh
  require_executable scripts/self-test.sh
  require_executable scripts/hooks/check-gate.sh
  require_executable scripts/hooks/block-git-add-all.sh
  require_executable scripts/hooks/block-push.sh
  require_executable scripts/hooks/scan-secrets.sh
  require_executable scripts/git-hooks/pre-commit
  if git_guard_probe "$ROOT"; then
    ok "active Git pre-commit hook blocks staged credentials"
  else
    fail "active Git pre-commit scanner (install prek from https://prek.j178.dev, keep the secret-scan hook in .pre-commit-config.yaml, and run: prek install --scope repo -t pre-commit -t pre-push; with a custom core.hooksPath, chain scripts/git-hooks/pre-commit and prek run --hook-stage pre-commit)"
  fi

  echo
  real_make_target check
  real_make_target test
  real_make_target test-one
  real_make_target build
  real_make_target run

  for adapter in .claude/settings.json .codex/hooks.json; do
    case "$adapter" in
      .claude/*) payload_has_word claude "$PAYLOAD_ACTIVE_SCOPES" || continue ;;
      .codex/*) payload_has_word codex "$PAYLOAD_ACTIVE_SCOPES" || continue ;;
    esac
    if jq -e . "$ROOT/$adapter" >/dev/null 2>&1; then
      ok "$adapter valid JSON"
    else
      fail "$adapter valid JSON"
      continue
    fi
    if jq -e 'any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and
        (.command | contains("scripts/hooks/session-context.sh")) and
        (.timeout > 0 and .timeout <= 2))' "$ROOT/$adapter" >/dev/null 2>&1; then
      ok "$adapter SessionStart context wired"
    else
      fail "$adapter SessionStart wired to scripts/hooks/session-context.sh (timeout <= 2)"
    fi
    require_executable scripts/hooks/session-context.sh
    if stop_hook_wired "$ROOT/$adapter" Stop \
       && stop_hook_wired "$ROOT/$adapter" SubagentStop; then
      ok "$adapter Stop hooks wired"
    else
      fail "$adapter Stop/SubagentStop hooks wired to check-gate.sh"
    fi
    case "$adapter" in
      .codex/*)
        require_executable scripts/hooks/guard-attached-git-dir.sh
        if pretool_hook_wired "$ROOT/$adapter" scripts/hooks/guard-attached-git-dir.sh; then
          ok "$adapter PreToolUse: attached Git-directory guard"
        else
          fail "$adapter PreToolUse wired to scripts/hooks/guard-attached-git-dir.sh"
        fi
        if codex_hooks_portable "$ROOT/$adapter"; then
          ok "$adapter hooks resolve the repo root portably"
        else
          fail "$adapter hooks must resolve the root with git rev-parse --show-toplevel, not CLAUDE_PROJECT_DIR"
        fi
        ;;
    esac
  done

  # Ambiguous branch ownership suppresses SessionStart output; explain it here.
  local_branches=$(awk '
    /^```agentic-flow-plan$/ {block=1; next}
    block && /^```$/ {block=0}
    block && /^branch: / {sub(/^branch: /, ""); print}
  ' "$ROOT"/docs/inprogress/*.md 2>/dev/null | sort | uniq -d || true)
  while IFS= read -r duplicate_branch; do
    [ -z "$duplicate_branch" ] || warn "multiple inprogress docs name branch $duplicate_branch; session context suppressed"
  done <<< "$local_branches"

  if ! payload_has_word ci "$PAYLOAD_ACTIVE_SCOPES"; then
    ok "CI adapter excluded"
  elif [ -f "$ROOT/.github/workflows/ci.yml" ]; then
    ok "CI workflow active: .github/workflows/ci.yml"
  elif [ -f "$ROOT/templates/ci/ci.yml" ]; then
    warn "CI template is inert; activate it when project Make targets are ready"
  else
    fail "CI workflow or inert template"
  fi

  # --skip-make-check says the caller already ran an equivalent gate, and `make check` runs
  # docs-index.sh --check as its first step. Running it again here is the same command
  # against the same state — it cannot reach a different verdict, so it only costs time. The
  # flag existed to stop exactly this double-run for the rest of the gate; it just never
  # covered this one, which fires unconditionally.
  if ! payload_has_word docs "$PAYLOAD_ACTIVE_SCOPES"; then
    ok "docs adapter excluded"
  elif [ "$SKIP_MAKE_CHECK" = true ]; then
    ok "docs index up to date (checked by the caller's gate)"
  elif "$ROOT/scripts/docs-index.sh" --check >/dev/null 2>&1; then
    ok "docs index up to date"
  else
    fail "docs index up to date (run scripts/docs-index.sh)"
  fi

  if command -v payload_ignored_paths >/dev/null 2>&1; then
    ignored_payload=$(payload_ignored_paths "$ROOT")
  else
    ignored_payload=""
  fi
  if [ -n "$ignored_payload" ]; then
    fail "payload paths are git-ignored:"
    printf '%s\n' "$ignored_payload" | sed 's/^/        /'
  else
    ok "payload paths are not git-ignored"
  fi

  # Behavior-derived, not text-derived: a `check` recipe can look wired yet still be red.
  if [ "$SKIP_MAKE_CHECK" = true ]; then
    ok "make check passes (skipped by explicit caller after equivalent gate)"
  elif [ "${AGENTIC_SELFTEST:-}" = "1" ]; then
    ok "make check passes (skipped inside self-test recursion guard)"
  elif (cd "$ROOT" && make check) >/dev/null 2>&1; then
    ok "make check passes"
  else
    fail "make check passes (run 'make check' to see why)"
  fi
fi

# Operator credentials are workstation state. Portable --scope repo never mints.
if [ "$SCOPE" != repo ] && [ -f "$ROOT/scripts/lib/identity.sh" ]; then
  # shellcheck disable=SC1091
  . "$ROOT/scripts/lib/identity.sh"
  identity_file=$(identity_config_path "$ROOT" 2>/dev/null || true)
  if [ -n "$identity_file" ] && [ -f "$identity_file" ]; then
    for identity_role in executor reviewer approver; do
      if identity_token "$ROOT" "$identity_role" --check >/dev/null 2>&1; then
        ok "identity $identity_role login and token scope"
      else
        fail "identity $identity_role login and token scope (run scripts/agentic-flow token $identity_role --check)"
      fi
    done
  fi
fi

# Labels live on GitHub, so portable --scope repo skips them.
if [ "$SCOPE" != repo ] && [ -x "$ROOT/scripts/create-tags.sh" ] &&
  grep -q 'github\.com' < <(git -C "$ROOT" config --get-regexp '^remote\..*\.url$' 2>/dev/null); then
  label_rc=0
  label_report=$(cd "$ROOT" && scripts/create-tags.sh --check 2>/dev/null) || label_rc=$?
  case "$label_rc" in
    0) ok 'workflow labels' ;;
    1) fail "$label_report (run scripts/create-tags.sh)" ;;
    *) warn 'could not check workflow labels (run scripts/create-tags.sh --check)' ;;
  esac
fi

echo
echo "Summary: $failures missing/failed, $warnings warning(s)."

if [ "$CHECK" = true ] && [ "$failures" -gt 0 ]; then
  exit 1
fi

exit 0
