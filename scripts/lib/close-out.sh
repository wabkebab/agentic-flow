#!/usr/bin/env bash
# shellcheck disable=SC2034 # Globals consumed by lifecycle attestation.
# Shared journal admission and deterministic close-out preparation.
# shellcheck disable=SC1091
. "${BASH_SOURCE[0]%/*}/handoff.sh"
. "${BASH_SOURCE[0]%/*}/brief.sh"

close_out_error() { printf 'close-out: %s\n' "$*" >&2; }

# Read the declaration from a trusted tree. Treat paths literally and reject
# special files, traversal, duplicates and harness policy before using entries.
close_out_inventory_mode() {
  local entry
  entry=$(GIT_LITERAL_PATHSPECS=1 git -C "$1" ls-tree "$2" -- "$3") || return 1
  case "$entry" in
    '100644 blob '*|'100755 blob '*) printf '%s\n' "${entry%% *}" ;;
    *) return 1 ;;
  esac
}

close_out_inventories() ( # root revision source destination output
  local root=$1 revision=$2 source=$3 dest=$4 output=$5
  local list=.agentic-flow/path-inventories entry path size
  : > "$output" || return 1
  entry=$(git -C "$root" ls-tree "$revision" -- "$list") || return 1
  [ -n "$entry" ] || return 0
  close_out_inventory_mode "$root" "$revision" "$list" >/dev/null || return 1
  size=$(git -C "$root" cat-file -s "$revision:$list") || return 1
  [ "$size" -le 65536 ] || return 1
  git -C "$root" show "$revision:$list" > "$output" || return 1
  # Validate raw bytes before Bash read (which can discard NUL).
  perl -ne 'exit 1 if /[\x00-\x09\x0b-\x1f\x7f]/; exit 1 if $. > 256' "$output" || return 1
  while IFS= read -r path || [ -n "$path" ]; do
    case "$path" in
      ''|/*|*/|*//*|"$source"|"$dest"|docs/README.md|config|config/*|.agentic-flow*|.git|.git/*) return 1 ;;
    esac
    case "/$path/" in */../*|*/./*) return 1 ;; esac
    close_out_inventory_mode "$root" "$revision" "$path" >/dev/null || return 1
  done < "$output"
  [ -z "$(LC_ALL=C sort "$output" | uniq -d)" ]
)

close_out_replace_path() { # source destination; stdin -> stdout, preserve line endings
  perl -e 'my ($old,$new)=@ARGV; while (<STDIN>) { s/\A\Q$old\E(?=\n?\z)/$new/; print or die $!; }' "$1" "$2"
}

close_out_inventory_delta() ( # root from to path source destination tmp
  local root=$1 from=$2 to=$3 path=$4 source=$5 dest=$6 tmp=$7 old_mode new_mode
  old_mode=$(close_out_inventory_mode "$root" "$from" "$path") || return 1
  new_mode=$(close_out_inventory_mode "$root" "$to" "$path") || return 1
  [ "$old_mode" = "$new_mode" ] || return 1
  git -C "$root" show "$from:$path" > "$tmp/inventory-before" || return 1
  close_out_replace_path "$source" "$dest" < "$tmp/inventory-before" > "$tmp/inventory-expected" || return 1
  git -C "$root" show "$to:$path" > "$tmp/inventory-after" || return 1
  cmp -s "$tmp/inventory-expected" "$tmp/inventory-after"
)

close_out_load() { # root doc tmp; read-only, all decisions come from replay
  local root=$1 doc=$2 tmp=$3 approval spec profile plan n step body stamp state expected count=0 target=''
  workflow_load "$root" && read_review_policy "$root" || return 3
  approval=$(brief_approval "$root/$doc") || return 3
  CLOSE_REV=${approval%%$'\t'*}
  spec=$(brief_parse "$root/$doc" "$doc" "$CLOSE_REV") || return 3
  profile=$(printf '%s' "$spec" | jq -r .profile)
  plan=$(printf '%s' "$spec" | jq -r .id)
  # shellcheck disable=SC2034 # Shared read-only GitHub adapter context.
  HANDOFF_ROOT=$root HANDOFF_TOKEN='' HANDOFF_PLAN=$plan HANDOFF_TMP=$tmp
  HANDOFF_REPO=$(identity_repository "$root") || return 3
  handoff_plan_read || return $?
  : > "$tmp/steps"
  while IFS= read -r step; do
    count=0
    for n in $HANDOFF_ISSUES; do
      body=$(jq -r .body "$tmp/$n.issue")
      stamp=$(printf '%s' "$body" | journal_stamp_lines body) || return 3
      [ "$(printf '%s' "$stamp" | jq -r .step)" = "$step" ] || continue
      count=$((count+1))
      [ "$(printf '%s' "$stamp" | jq -r .approved)" = "$CLOSE_REV" ] || {
        close_out_error "#$n lacks the approved revision stamp"; return 3;
      }
      grep -Fxq "<!-- agentic-flow:topology:$profile -->" <<< "$body" || {
        close_out_error 'legacy or mismatched topology; close out by hand'; return 3;
      }
      journal_context "$body" || return 3
      expected="step-strict"
      [ "$profile" != standard ] || expected=work-standard
      [ "$JOURNAL_TOPOLOGY" = "$expected" ] || { close_out_error 'legacy or mismatched topology; close out by hand'; return 3; }
      state=$(jq -r .state "$tmp/$n.replay")
      expected=approved
      [ "$profile" != standard ] || { expected=${CLOSE_TARGET_STATE:-closing}; target=$n; }
      [ "$state" = "$expected" ] || { close_out_error "#$n journal state $state; expected $expected"; return 3; }
      jq -e 'any(.accepted[];.event=="approve")' "$tmp/$n.replay" >/dev/null || return 3
      jq -r --arg step "$step" --argjson issue "$n" '
        [$step, $issue, ([.accepted[]|select(.event=="approve")]|last|.head),
         ([.accepted[]|select(.event=="submit")|.head]|unique|join(",")),
         ([.accepted[]|select(.event=="bounce")]|length)] | @tsv' "$tmp/$n.replay" >> "$tmp/steps" || return 3
    done
    [ "$count" = 1 ] || { close_out_error "expected exactly one issue for $step"; return 3; }
  done < <(printf '%s' "$spec" | jq -r '.steps[].id')
  expected=$(printf '%s' "$spec" | jq '.steps|length')
  [ "$profile" != strict ] || expected=$((expected+1))
  [ "$(printf '%s\n' "$HANDOFF_ISSUES" | wc -w | tr -d ' ')" = "$expected" ] || {
    close_out_error 'plan discovery differs from declared steps'; return 3;
  }
  if [ "$profile" = strict ]; then
    target=$HANDOFF_TRACKER
    if [ -z "$target" ] || ! jq -r .body "$tmp/$target.issue" | grep -Fxq '<!-- agentic-flow:topology:strict -->'; then
      close_out_error 'legacy tracker topology; close out by hand'; return 3
    fi
    [ -n "$target" ] && [ "$(jq -r .state "$tmp/$target.replay")" = "${CLOSE_TARGET_STATE:-closing}" ] || {
      close_out_error 'tracker journal must be closing'; return 3;
    }
  fi
  CLOSE_TARGET=$target CLOSE_SPEC=$spec
}

close_out_cmd() (
  local path inventory_dir i=0
  local action=${1:-} doc=${2:-} pr='' pr_source=source=final-approval dry=false root tmp dest tracking dirty
  [ "$#" -ge 2 ] || return 2
  shift 2
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --pr) [ "$#" -ge 2 ] && [ -n "$2" ] || return 2; pr=$2; shift 2 ;;
      --dry-run) dry=true; shift ;;
      *) return 2 ;;
    esac
  done
  case "$action" in prep|finish) ;; *) return 2 ;; esac
  case "$doc" in docs/inprogress/*.md|docs/done/*.md) ;; *) return 2 ;; esac
  case "$doc" in *'/../'*|*'/./'*|*'//'*) return 2 ;; esac
  root=$(git rev-parse --show-toplevel) || return 3
  cd "$root" || return 3
  [ -f "$doc" ] && [ ! -L "$doc" ] || return 3
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentic-close-out.XXXXXX") || return 3
  trap 'rm -rf "$tmp"' EXIT
  if [ "$action" = finish ]; then
    [ -z "$pr" ] && [ "$dry" = false ] || return 2
    "$root/scripts/lifecycle-status.sh" --doc "$doc" --phase close-out --check --verify-evidence > "$tmp/lifecycle" || { cat "$tmp/lifecycle"; return 3; }
    cat "$tmp/lifecycle"
    grep -Eq '^READY[[:space:]]' "$tmp/lifecycle" || { close_out_error 'lifecycle did not reach READY'; return 3; }
    tracking=$(sed -n 's/^- \*\*Tracking issue:\*\* url=//p' "$doc")
    [[ "$tracking" =~ ^https://github.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/[1-9][0-9]*$ ]] || return 3
    handoff_cmd "${tracking##*/}" close --as approver
    return $?
  fi
  if [ -n "$pr" ]; then
    [[ "$pr" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$ ]] || { close_out_error 'prep requires a real PR URL when --pr is supplied'; return 3; }
  fi
  # A done document is an idempotent no-op, including after finish.
  case "$doc" in docs/done/*) printf 'Already prepared: %s\n' "$doc"; return 0 ;; esac
  dirty=$(git status --porcelain) || return 3
  [ -z "$dirty" ] || { close_out_error 'prep requires a clean worktree'; return 3; }
  brief_approved_at_head "$doc" "$(brief_approval "$doc" | cut -f1)" || return 3
  CLOSE_TARGET_STATE=closing
  close_out_load "$root" "$doc" "$tmp" || return $?
  if [ -n "$pr" ]; then
    case "$pr" in "https://github.com/$HANDOFF_REPO/pull/"*) ;; *) close_out_error 'PR repository differs from origin'; return 3 ;; esac
    review_retry review_bounded gh api "repos/$HANDOFF_REPO/pulls/${pr##*/}" > "$tmp/pr" || return 3
    jq -e --arg repo "$HANDOFF_REPO" --argjson number "${pr##*/}" '.number==$number and .base.repo.full_name==$repo and (.head.sha|test("^[a-f0-9]{40}$"))' "$tmp/pr" >/dev/null || return 3
    pr_source="url=$pr"
  fi
  dest="docs/done/${doc##*/}"
  [ ! -e "$dest" ] || { close_out_error "destination exists: $dest"; return 3; }
  close_out_inventories "$root" HEAD "$doc" "$dest" "$tmp/inventories" || {
    close_out_error 'invalid .agentic-flow/path-inventories declaration'; return 3;
  }
  if [ -e .agentic-flow/path-inventories ] || [ -L .agentic-flow/path-inventories ]; then
    [ ! -L .agentic-flow ] && [ -f .agentic-flow/path-inventories ] && [ ! -L .agentic-flow/path-inventories ] &&
      cmp -s .agentic-flow/path-inventories "$tmp/inventories" || return 3
  fi
  while IFS= read -r path || [ -n "$path" ]; do
    inventory_dir=$path
    while [ "$inventory_dir" != "${inventory_dir%/*}" ]; do
      [ ! -L "$inventory_dir" ] || return 3
      inventory_dir=${inventory_dir%/*}
    done
    [ -f "$path" ] && [ ! -L "$path" ] && [ ! -L "$inventory_dir" ] || return 3
    git show "HEAD:$path" > "$tmp/inventory-before" || return 3
    cmp -s "./$path" "$tmp/inventory-before" || return 3
    i=$((i+1))
    close_out_replace_path "$doc" "$dest" < "$path" > "$tmp/inventory-$i" || return 3
  done < "$tmp/inventories"
  tracking="https://github.com/$HANDOFF_REPO/issues/$CLOSE_TARGET"
  awk -v steps="$tmp/steps" -v tracking="$tracking" -v pr_source="$pr_source" '
    /^## Tracker$/ {print; while((getline row < steps)>0) {split(row,a,"\t"); print "- [x] " a[1] " — #" a[2] "; approved=" a[3] "; submissions=" a[4]}; close(steps); tracker=1; next}
    tracker && /^##? |^---$/ {tracker=0}
    tracker {next}
    /^> \*\*Type:\*\* .* · \*\*Status:\*\* / {sub(/ · \*\*Status:\*\* .*/," · **Status:** ✅ Done")}
    /^- \*\*Tracking issue:\*\* / {$0="- **Tracking issue:** url=" tracking}
    /^- \*\*Implementation head:\*\* / {$0="- **Implementation head:** source=pr-head"}
    /^- \*\*Implementation PR:\*\* / {$0="- **Implementation PR:** " pr_source}
    /^- \*\*Verification evidence:\*\* / {$0="- **Verification evidence:** source=final-approval-run"}
    /^- \*\*Review verdict:\*\* / {$0="- **Review verdict:** source=close-out-attestation"}
    /^- \*\*Memory:\*\* pending$/ {$0="- **Memory:** status=n/a"}
    {print}
  ' "$doc" > "$tmp/prepared"
  [ "$(brief_normalize < "$doc" | git hash-object --stdin)" = "$(brief_normalize < "$tmp/prepared" | git hash-object --stdin)" ] || {
    close_out_error 'preparation changed non-bookkeeping content'; return 3;
  }
  "$root/scripts/lifecycle-status.sh" --doc "$tmp/prepared" --validate-doc-status || return 3
  i=0
  while IFS= read -r path || [ -n "$path" ]; do
    i=$((i+1))
    cmp -s "./$path" "$tmp/inventory-$i" && continue
    if [ "$dry" = true ]; then
      printf 'Would update and stage %s\n' "$path"
    else
      cat "$tmp/inventory-$i" > "$path" && git --literal-pathspecs add -- "$path" || return 3
    fi
  done < "$tmp/inventories"
  if [ "$dry" = true ]; then diff -u "$doc" "$tmp/prepared" || [ "$?" = 1 ]; printf 'Would move %s to %s and stage the doc and docs/README.md\n' "$doc" "$dest"; return 0; fi
  cat "$tmp/prepared" > "$doc"
  mkdir -p docs/done
  git mv -- "$doc" "$dest" || return 3
  AGENTIC_PROJECT_ROOT=$root "$root/scripts/docs-index.sh" || return 3
  git add -- "$dest" docs/README.md || return 3
  printf 'Prepared %s; review staged changes and commit.\n' "$dest"
)
