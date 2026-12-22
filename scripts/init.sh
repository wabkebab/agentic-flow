#!/usr/bin/env bash
# init.sh — adopt the agentic-flow scaffold into a target project.
#
# Usage:
#   scripts/init.sh <target-dir> --name <kebab> [--stack <profile>]
#                   [--owner-login <login>] [--claude-only] [--git-init] [--yes] [--dry-run]
#
# Without --yes, a terminal run offers to resolve merge candidates and runs setup at the Git root.
# Non-terminal runs leave the candidates for a hand merge.
set -euo pipefail

case $0 in */*) self_dir=${0%/*} ;; *) self_dir=. ;; esac
SRC=$(cd "$self_dir/.." && pwd -P)
PROJECT_NAME=""
OWNER_LOGIN=""
STACK=""
CLAUDE_ONLY=false
GIT_INIT=false
YES=false
DRY=false
DST=""
STACK_SET=false
CLAUDE_ONLY_SET=false
GIT_INIT_SET=false
TOKEN="$(printf '{%sPROJECT_NAME}%s' '{' '}')"
TOKEN_RE="$(printf '{%s[A-Z][A-Z0-9_]*}%s' '{' '}')"

usage() {
  sed -n '2,9p' "$0" >&2
}

die() {
  echo "error: $*" >&2
  exit 1
}

detect_stack() {
  local target="$1" profile_file profile marker
  for profile_file in "$SRC"/profiles/*.tsv; do
    profile=${profile_file##*/}; profile=${profile%.tsv}
    [ "$profile" = generic ] && continue
    while IFS="$(printf '\t')" read -r key marker; do
      [ "$key" = detect ] || continue
      if [ -f "$target/$marker" ]; then
        printf '%s\n' "$profile"
        return
      fi
    done < "$profile_file"
  done
  printf '%s\n' generic
}

available_profiles() {
  local profile_file profile_name names=""
  for profile_file in "$SRC"/profiles/*.tsv; do
    profile_name=${profile_file##*/}
    names="${names}${names:+|}${profile_name%.tsv}"
  done
  printf '%s\n' "$names"
}

target_in_git_repo() {
  local target="$1"
  [ -d "$target" ] || return 1
  git -C "$target" rev-parse --is-inside-work-tree >/dev/null 2>&1
}

prompt_required_name() {
  local value
  while true; do
    printf 'Project name (--name): ' >&2
    IFS= read -r value || die "failed to read --name"
    if is_kebab "$value"; then
      PROJECT_NAME="$value"
      return
    fi
    echo "Enter kebab-case lowercase letters, numbers, and hyphens." >&2
  done
}

prompt_stack() {
  local default value
  default=$(detect_stack "$TARGET_ABS")
  while true; do
    printf 'Stack profile (--stack) [%s, default: %s]: ' "$(available_profiles)" "$default" >&2
    IFS= read -r value || die "failed to read --stack"
    [ -n "$value" ] || value="$default"
    [ "$value" = none ] && value=generic
    if [ -f "$SRC/profiles/$value.tsv" ]; then
      STACK="$value"
      return
    fi
    echo "Enter one of: $(available_profiles)." >&2
  done
}

prompt_yes_no() {
  local prompt="$1" default="$2" value
  while true; do
    printf '%s ' "$prompt" >&2
    IFS= read -r value || die "failed to read prompt"
    [ -n "$value" ] || value="$default"
    case "$value" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
      *) echo "Enter yes or no." >&2 ;;
    esac
  done
}

is_kebab() {
  case "$1" in
    ""|*-|-*|*--*) return 1 ;;
  esac
  case "$1" in
    *[!a-z0-9-]*) return 1 ;;
  esac
  return 0
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --owner-login)
      [ "$#" -ge 2 ] || die "--owner-login requires a value"
      OWNER_LOGIN="$2"; shift 2 ;;
    --owner-login=*) OWNER_LOGIN="${1#*=}"; shift ;;
    --name)
      [ "$#" -ge 2 ] || die "--name requires a value"
      PROJECT_NAME="$2"; shift 2 ;;
    --name=*)
      PROJECT_NAME="${1#--name=}"; shift ;;
    --stack)
      [ "$#" -ge 2 ] || die "--stack requires a value"
      STACK="$2"; STACK_SET=true; shift 2 ;;
    --stack=*)
      STACK="${1#--stack=}"; STACK_SET=true; shift ;;
    --claude-only)
      CLAUDE_ONLY=true; CLAUDE_ONLY_SET=true; shift ;;
    --git-init)
      GIT_INIT=true; GIT_INIT_SET=true; shift ;;
    --yes)
      YES=true; shift ;;
    --dry-run|-n)
      DRY=true; shift ;;
    --help|-h)
      usage; exit 0 ;;
    -*)
      die "unknown flag: $1" ;;
    *)
      [ -z "$DST" ] || die "multiple target dirs provided"
      DST="$1"; shift ;;
  esac
done

[ -n "$DST" ] || { usage; die "no target dir provided"; }
if [ ! -d "$DST" ]; then
  TARGET_ABS="$DST"
else
  TARGET_ABS=$(cd "$DST" && pwd -P)
fi
[ "$TARGET_ABS" != "$SRC" ] || die "target is the agentic-flow repo itself"

if [ "$YES" = false ] && [ ! -t 0 ]; then
  YES=true
fi

if [ "$YES" = false ]; then
  [ -n "$PROJECT_NAME" ] || prompt_required_name
  if [ "$STACK_SET" = false ]; then
    prompt_stack
  fi
  if [ "$CLAUDE_ONLY_SET" = false ]; then
    if prompt_yes_no "Claude-only mode (--claude-only)? [y/N]:" "n"; then
      CLAUDE_ONLY=true
    fi
  fi
  if [ "$GIT_INIT_SET" = false ] && ! target_in_git_repo "$TARGET_ABS"; then
    if prompt_yes_no "Initialize git repo (--git-init)? [y/N]:" "n"; then
      GIT_INIT=true
    fi
  fi
else
  [ -n "$PROJECT_NAME" ] || { usage; die "--name is required in non-interactive mode"; }
  if [ "$STACK_SET" = false ]; then
    STACK=$(detect_stack "$TARGET_ABS")
  fi
fi

is_kebab "$PROJECT_NAME" || die "--name must be kebab-case lowercase letters, numbers, and hyphens"
[ "$STACK" = none ] && STACK=generic
[ -f "$SRC/profiles/$STACK.tsv" ] \
  || die "--stack must name a profile in profiles/ ('none' aliases generic)"

if [ -z "$OWNER_LOGIN" ]; then
  OWNER_LOGIN=$(gh api user --jq .login 2>/dev/null) || OWNER_LOGIN=""
fi
[[ "$OWNER_LOGIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$ ]] || die "provide a valid --owner-login (gh api user unavailable)"

# Claude-only means the Codex and OpenCode adapters are dead weight in the target: hooks
# that no tool reads, skills no runtime scans. AGENTS.md is deliberately not in this set —
# it is `core` scope and ships with its OPT-OUT banner so CLAUDE.md's link still resolves.
EXCLUDE_SCOPE_ARGS=()
EXCLUDED_SCOPES=""
if [ "$CLAUDE_ONLY" = true ]; then
  EXCLUDE_SCOPE_ARGS=( --exclude-scope=codex --exclude-scope=opencode )
  EXCLUDED_SCOPES="codex opencode"
fi

if [ "$DRY" = true ]; then
  "$SRC/scripts/export.sh" --dry-run "${EXCLUDE_SCOPE_ARGS[@]+"${EXCLUDE_SCOPE_ARGS[@]}"}" "$DST"
  echo
  echo "Dry run only; no files were initialized."
  exit 0
fi

# The Git hooks need prek. Stop before the first write, so a failed init leaves nothing behind.
command -v prek >/dev/null 2>&1 \
  || die "prek is required for the Git hooks. Install it (https://prek.j178.dev), then run init again."

if [ ! -d "$DST" ]; then
  mkdir -p "$DST"
fi
TARGET_ABS=$(cd "$DST" && pwd -P)

if [ "$GIT_INIT" = true ]; then
  if git -C "$TARGET_ABS" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    die "--git-init is only allowed when the target is not already inside a git repo"
  fi
  git -C "$TARGET_ABS" init >/dev/null
  echo "initialized git repo: $TARGET_ABS"
fi

preexisting_claude=false
preexisting_agents=false
preexisting_makefile=false
preexisting_ci_template=false
[ -e "$TARGET_ABS/CLAUDE.md" ] && preexisting_claude=true
[ -e "$TARGET_ABS/AGENTS.md" ] && preexisting_agents=true
[ -e "$TARGET_ABS/Makefile" ] && preexisting_makefile=true
[ -e "$TARGET_ABS/templates/ci/ci.yml" ] && preexisting_ci_template=true

"$SRC/scripts/export.sh" "${EXCLUDE_SCOPE_ARGS[@]+"${EXCLUDE_SCOPE_ARGS[@]}"}" "$TARGET_ABS"

# Export can leave a candidate version when an existing file needs merging.
# Pass the target explicitly so config init also works before the first installed stamp.
# shellcheck source=scripts/lib/config.sh
. "$SRC/scripts/lib/config.sh"
config_cmd "$TARGET_ABS" init --missing

# shellcheck source=scripts/lib/git-guards.sh
. "$SRC/scripts/lib/git-guards.sh"
if target_in_git_repo "$TARGET_ABS"; then
  git_guard_enable "$TARGET_ABS" || echo 'warning: could not configure the Git pre-commit hook' >&2
fi

render_review_policy() {
  local owner_token
  owner_token=$(printf '{%sOWNER_LOGIN}%s' '{' '}')
  sed "s/$owner_token/$OWNER_LOGIN/g; /^owner=/d" "$1" > "$2" &&
    printf 'owner=%s\n' "$OWNER_LOGIN" >> "$2"
}

render_guidance() {
  local input="$1" output="$2" opt
  if [ "$CLAUDE_ONLY" = false ]; then
    sed "s/$TOKEN/$PROJECT_NAME/g" "$input" > "$output"
    return
  fi
  opt="This project opts out of the default two-agent split: Claude both plans/reviews and executes; keep the document lifecycle and review discipline, drop agent:codex labels and git-codex."
  awk -v opt="$opt" '
    in_block == 0 && /<!-- OPT-OUT:/ { print opt; in_block=1; next }
    in_block == 1 {
      if ($0 ~ /-->/) in_block=0
      next
    }
    { print }
  ' "$input" | sed "s/$TOKEN/$PROJECT_NAME/g" > "$output"
}

render_makefile() {
  cp -- "$1" "$2" && "$SRC/scripts/render-stack-profile.sh" "$STACK" "$2"
}

render_ci() {
  cp -- "$1" "$2" && "$SRC/scripts/render-stack-profile.sh" "$STACK" --ci "$2"
}

render_in_place() {
  local renderer="$1" file="$2" tmp="$2.tmp.$$"
  [ -f "$file" ] || return 0
  if "$renderer" "$file" "$tmp"; then
    mv -- "$tmp" "$file"
  else
    rm -f -- "$tmp"
    return 1
  fi
}

payload_walk_render() {
  case "$1" in
    .agentic-flow-review-policy) render_review_policy "$2" "$3" ;;
    CLAUDE.md|AGENTS.md)          render_guidance "$2" "$3" ;;
    Makefile)                    render_makefile "$2" "$3" ;;
    templates/ci/ci.yml)         render_ci "$2" "$3" ;;
    *)                            cp -- "$2" "$3" ;;
  esac
}

render_in_place render_review_policy "$TARGET_ABS/.agentic-flow-review-policy"
render_in_place render_review_policy "$TARGET_ABS/.agentic-flow-review-policy.agentic-new"

if [ "$preexisting_claude" = false ]; then
  render_in_place render_guidance "$TARGET_ABS/CLAUDE.md"
fi
if [ "$preexisting_agents" = false ]; then
  render_in_place render_guidance "$TARGET_ABS/AGENTS.md"
fi
render_in_place render_guidance "$TARGET_ABS/CLAUDE.md.agentic-new"
render_in_place render_guidance "$TARGET_ABS/AGENTS.md.agentic-new"

stack_stamp="$TARGET_ABS/.agentic-flow-stack"
stack_candidate="$TARGET_ABS/.agentic-flow-stack-candidate"
if [ "$preexisting_makefile" = false ]; then
  render_in_place render_makefile "$TARGET_ABS/Makefile"
fi
if [ "$preexisting_makefile" = true ] || [ -f "$stack_candidate" ]; then
  printf '%s\n' "$STACK" > "$stack_candidate"
else
  printf '%s\n' "$STACK" > "$stack_stamp"
fi
render_in_place render_makefile "$TARGET_ABS/Makefile.agentic-new" 2>/dev/null || true
if [ "$preexisting_ci_template" = false ]; then
  render_in_place render_ci "$TARGET_ABS/templates/ci/ci.yml"
fi
echo "Applied $STACK stack profile; verify its Make recipes match the project."

token_files=""
for f in "$TARGET_ABS/CLAUDE.md" "$TARGET_ABS/AGENTS.md" \
         "$TARGET_ABS/CLAUDE.md.agentic-new" "$TARGET_ABS/AGENTS.md.agentic-new"; do
  if [ -f "$f" ] && grep -Eq "$TOKEN_RE" "$f"; then
    token_files="${token_files}
$f"
  fi
done
[ -z "$token_files" ] || die "unfilled template tokens remain:$token_files"

candidate_version="$TARGET_ABS/.agentic-flow-candidate-version"
if [ ! -f "$candidate_version" ] || { [ "$YES" = false ] && [ -t 0 ]; }; then
  # shellcheck disable=SC1091 # The helper is sourced from this scaffold checkout.
  . "$SRC/scripts/lib/payload-apply.sh"
  manifest="$SRC/config/payload.tsv"
  payload_resolve_installation "$TARGET_ABS" "$manifest" "$EXCLUDED_SCOPES"
  payload_load_manifest "$manifest"
  payload_expand_files "$SRC"

  candidate=$(find "$TARGET_ABS" -type f -name '*.agentic-new*' -print -quit)
  if [ -n "$candidate" ] && [ "$YES" = false ] && [ -t 0 ]; then
    payload_walk_candidates "$TARGET_ABS" .claude/settings.json .codex/hooks.json
    candidate=$(find "$TARGET_ABS" -type f -name '*.agentic-new*' -print -quit)
  fi
  if [ -z "$candidate" ]; then
    # Record the rendered bytes before advancing a pending version.
    payload_write_installation "$TARGET_ABS" "$manifest"
    if [ -f "$candidate_version" ]; then
      payload_stamp_version "$SRC" "$TARGET_ABS" 0
    fi
    if [ -f "$stack_candidate" ]; then
      mv -- "$stack_candidate" "$stack_stamp"
    fi
  fi
fi

# The CI renderer removes its template markers. Keep them available to the walk,
# and render the unsuffixed copy for a hand merge if it is still pending.
if [ "$preexisting_ci_template" = true ]; then
  render_in_place render_ci "$TARGET_ABS/templates/ci/ci.yml.agentic-new" 2>/dev/null || true
fi

echo
if command -v gh >/dev/null 2>&1 && (cd "$TARGET_ABS" && gh repo view >/dev/null 2>&1); then
  (cd "$TARGET_ABS" && scripts/create-tags.sh) \
    || echo "warning: could not create GitHub workflow labels — rerun scripts/create-tags.sh later." >&2
else
  echo "Skipping GitHub workflow labels (no gh auth / GitHub remote yet) — run scripts/create-tags.sh once the repo exists on GitHub."
fi

echo
(cd "$TARGET_ABS" && scripts/doctor.sh)

echo
echo "Initialized agentic-flow scaffold in $TARGET_ABS."
if [ "$YES" = true ]; then
  echo "Ran non-interactively with --yes."
fi

setup_hint='run scripts/agentic-flow setup in a terminal to choose stations and plan defaults.'
if ! git_root=$(git -C "$TARGET_ABS" rev-parse --show-toplevel 2>/dev/null); then
  echo "After git init and adding a GitHub origin, $setup_hint"
elif [ "$TARGET_ABS" != "$git_root" ]; then
  echo 'Next: setup supports only a Git top-level adoption; use roles set and config set.'
elif [ "$YES" = true ] || [ ! -t 0 ]; then
  echo "Next: $setup_hint"
else
  (cd "$TARGET_ABS" && scripts/agentic-flow setup)
fi
