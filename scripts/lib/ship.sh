#!/usr/bin/env bash
# Human and approver shipping share phases derived from Git, PR and lifecycle.
# shellcheck disable=SC1091,SC2034
. "${BASH_SOURCE[0]%/*}/close-out.sh"
. "${BASH_SOURCE[0]%/*}/andon.sh"
. "${BASH_SOURCE[0]%/*}/identity.sh"
. "${BASH_SOURCE[0]%/*}/config.sh"

ship_error() { printf 'ship: %s\n' "$*" >&2; }

ship_read_token() {
  [ "${SHIP_APPROVER:-false}" = true ] || return 0
  local now
  now=$(date +%s) || return 5
  if [ -n "$SHIP_READ_TOKEN" ] && [ "$now" -ge "$SHIP_READ_AT" ] &&
    [ "$((now-SHIP_READ_AT))" -lt 1800 ]; then return 0; fi
  SHIP_READ_TOKEN=$(identity_token "$SHIP_ROOT" approver --ship-read) && [ -n "$SHIP_READ_TOKEN" ] || return 5
  SHIP_READ_AT=$now
}

ship_read_gh() {
  local HANDOFF_TOKEN=${SHIP_READ_TOKEN:-${HANDOFF_TOKEN:-}}
  handoff_gh "$@"
}

ship_default_branch() (
  set -o pipefail
  local branch
  branch=$(handoff_gh api "repos/$HANDOFF_REPO" | head -c 65537 |
    jq -Rser 'if utf8bytelength<=65536 then fromjson else error("oversized repository") end |
      .default_branch | select(type=="string" and length>0 and length<=1024 and (test("[[:cntrl:]]")|not))') || return 5
  git check-ref-format "refs/heads/$branch" || return 5
  printf '%s\n' "$branch"
)

ship_authority() (
  set -o pipefail
  local ref
  ref=$(jq -nr --arg branch "refs/heads/$SHIP_DEFAULT_BRANCH" '$branch|@uri') || return 5
  ship_read_gh api "repos/$HANDOFF_REPO/contents/.agentic-flow/config?ref=$ref" |
    head -c 131073 | jq -Rserj 'if utf8bytelength<=131072 then fromjson else error("oversized config response") end |
      select(.type=="file" and .encoding=="base64" and (.size|type=="number" and .>=0 and .<=65536)) |
      .size as $size | .content | gsub("\n";"") | @base64d | select(utf8bytelength==$size)' |
    perl "$CONFIG_LIB/config-data.pl" "$SHIP_ROOT" '' local ship-authority
)

ship_guard() { # contents-write token; records the qualifying ruleset for --check-guard
  local HANDOFF_TOKEN=$1 branch encoded ids id
  branch=$(ship_default_branch) || { ship_error 'guard could not read the default branch'; return 3; }
  if [ -n "$SHIP_DEFAULT_BRANCH" ] && [ "$branch" != "$SHIP_DEFAULT_BRANCH" ]; then
    ship_error 'guard refused because the default branch changed'
    return 3
  fi
  encoded=$(jq -nr --arg branch "$branch" '$branch|@uri') || return 3
  ids=$(set -o pipefail
    handoff_gh api "repos/$HANDOFF_REPO/rules/branches/$encoded" | head -c 262145 |
      jq -Rser '
        if utf8bytelength<=262144 then fromjson else error("oversized effective rules response") end |
        if type=="array" and length<100 then . else error("invalid effective rules response") end |
        [ .[] | select(.type=="update") | .ruleset_id |
          select(type=="number" and .>0 and floor==.) ] | unique | .[]'
  ) || ids=''
  while IFS= read -r id; do
    [ -n "$id" ] || break
    if (set -o pipefail
      handoff_gh api "repos/$HANDOFF_REPO/rulesets/$id" | head -c 262145 |
        jq -Rse --argjson id "$id" '
          if utf8bytelength<=262144 then fromjson else error("oversized ruleset response") end |
          .id==$id and .enforcement=="active" and .current_user_can_bypass=="never"' >/dev/null); then
      SHIP_GUARD_RULESET=$id
      return 0
    fi
  done <<< "$ids"
  ship_error "guard refused: $branch needs an effective update rule from an active ruleset with current_user_can_bypass=never"
  return 3
}

ship_preflight_guard() {
  local token
  token=$(identity_token "$SHIP_ROOT" approver --contents-write) && [ -n "$token" ] || return 5
  ship_guard "$token"
}

ship_list_runs() { # optional query parameters, ending with &
  local listing endpoint="repos/$HANDOFF_REPO/actions/workflows/${REVIEW_WORKFLOW##*/}/runs?${1:-}per_page=100"
  if [ "${SHIP_APPROVER:-false}" != true ]; then
    ship_read_gh api "$endpoint"
    return $?
  fi
  if ! listing=$(ship_read_gh api "$endpoint" 2>"$HANDOFF_TMP/ci-error"); then
    cat "$HANDOFF_TMP/ci-error" >&2
    if grep -q 'HTTP 404' "$HANDOFF_TMP/ci-error"; then
      ship_error 'workflow runs unavailable (HTTP 404). Check Actions: read on the approver installation and the policy workflow.'
    fi
    return 5
  fi
  printf '%s\n' "$listing"
}

ship_approver_start() {
  local check_guard=$1 runs count
  export AGENTIC_REQUIRE_IDENTITY=approver GH_HOST=github.com GH_CONFIG_DIR="$HANDOFF_TMP/gh"
  unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_REPO GH_DEBUG
  if [ "$check_guard" = true ]; then
    ship_preflight_guard || return $?
    ship_read_token || return $?
    runs=$(ship_list_runs) || return $?
    count=$(jq -er '.workflow_runs | if type=="array" and length<100 then length else error("invalid run listing") end' <<< "$runs") || return 5
    printf 'effective rule=update ruleset_id=%s current_user_can_bypass=never run_count=%s\n' "$SHIP_GUARD_RULESET" "$count"
    return 0
  fi
  ship_merge_start
}

ship_approver_authority() {
  local authority
  ship_read_token || return $?
  if ! SHIP_DEFAULT_BRANCH=$(HANDOFF_TOKEN=$SHIP_READ_TOKEN ship_default_branch) ||
    ! authority=$(ship_authority); then
    ship_error 'shipping authority is unknown on the default branch'
    return 5
  fi
  SHIP_PUSH_AUTHORITY=$(jq -r .push <<< "$authority") || return 5
  SHIP_MERGE_AUTHORITY=$(jq -r .merge <<< "$authority") || return 5
  if [ "$SHIP_PUSH_AUTHORITY" = approver ]; then
    if [ "$SHIP_BRANCH" = "$SHIP_DEFAULT_BRANCH" ]; then
      ship_error 'approver push refused on the default branch'
      return 3
    fi
    ship_preflight_guard || return $?
  fi
  if [ "$SHIP_MERGE_AUTHORITY" = approver ]; then ship_preflight_guard || return $?; fi
}

ship_clean() {
  local dirty
  dirty=$(git status --porcelain) || return 1
  [ -z "$dirty" ] || { ship_error 'commit the staged/uncommitted close-out before shipping:'; printf '%s\n' "$dirty" >&2; return 1; }
}
ship_gate_key() (
  set -o pipefail
  local tree digest stamp harness=unknown
  # Make recipes, the exported suite and its payload, and the scaffold lint inputs.
  local inputs=(GNUmakefile makefile Makefile .shellcheckrc scripts config templates profiles
    .agents .claude .codex .github .opencode docs/templates)
  [ "$(git rev-parse HEAD)" = "$SHIP_HEAD" ] || return 1
  tree=$(git rev-parse "$SHIP_HEAD^{tree}") || return 1
  digest=$(git ls-tree -r -z "$SHIP_HEAD" -- "${inputs[@]}" | shasum -a 256) || return 1
  for stamp in .agentic-flow-version VERSION; do
    [ -e "$stamp" ] || continue
    [ -f "$stamp" ] || return 1
    harness=$(head -c 257 "$stamp") || return 1
    harness=${harness%%$'\n'*}
    [ -n "$harness" ] && [ "${#harness}" -le 256 ] || return 1
    break
  done
  jq -nc --arg tree "$tree" --arg hash "${digest%% *}" --arg harness "$harness" \
    '{v:1,tree:$tree,gate_hash:$hash,harness:$harness}'
)

ship_gate_matches() (
  set -o pipefail
  local record=$1 key=$2
  [ -f "$record" ] || return 1
  head -c 4097 "$record" | jq -Rse --argjson key "$key" 'utf8bytelength<=4096 and (fromjson |
    {v,tree,gate_hash,harness}==$key and (.passed_at|type=="number" and .>=0 and floor==.))' \
    >/dev/null 2>&1
)

ship_gate_forget() {
  if [ -n "$2" ] && ship_gate_matches "$1" "$2"; then rm -f -- "$1"; fi
}

ship_gate_save() {
  local record=$1 key=$2 tmp
  mkdir -p -- "${record%/*}" && [ ! -d "$record" ] || return 1
  tmp=$(mktemp "${record}.XXXXXX") || return 1
  if jq -n --argjson key "$key" '$key+{passed_at:(now|floor)}' > "$tmp" &&
    mv -f -- "$tmp" "$record"; then return 0; fi
  rm -f -- "$tmp"
  return 1
}

# Query without executing recipes. Status 1 means an existing target is out of date.
# Only an explicitly missing target is optional. Parse/build errors fail closed.
ship_gate() {
  local rc=0 common='' record='' key=''
  if common=$(git rev-parse --path-format=absolute --git-common-dir) && key=$(ship_gate_key); then
    record="$common/agentic-flow/gate/$SHIP_PLAN.json"
    if [ "${SHIP_FORCE_GATE:-false}" = true ]; then
      ship_gate_forget "$record" "$key" || { ship_error 'could not invalidate ship-gate record'; return 1; }
    elif ship_gate_matches "$record" "$key"; then
      printf 'ship: ship-gate already passed for this tree.\n'
      return 0
    fi
  fi
  LC_ALL=C make -C "$SHIP_ROOT" -q ship-gate > "$HANDOFF_TMP/ship-gate-probe" 2>&1 || rc=$?
  case "$rc" in
    0|1) ;;
    *)
      if grep -q "No rule to make target .ship-gate'" "$HANDOFF_TMP/ship-gate-probe"; then
        printf 'ship: ship-gate target is not defined; continuing.\n'
        return 0
      fi
      cat "$HANDOFF_TMP/ship-gate-probe" >&2
      ship_gate_forget "$record" "$key" || ship_error 'could not invalidate ship-gate record'
      ship_error 'could not inspect ship-gate target'; return 1 ;;
  esac
  # CI runs make test before ship-gate, so a push that passes only ship-gate can still fail CI.
  if ! make -C "$SHIP_ROOT" test; then
    ship_gate_forget "$record" "$key" || ship_error 'could not invalidate ship-gate record'
    ship_error 'make test failed; stopping before push'
    return 1
  fi
  if ! make -C "$SHIP_ROOT" ship-gate; then
    ship_gate_forget "$record" "$key" || ship_error 'could not invalidate ship-gate record'
    ship_error 'ship-gate failed; stopping before push'
    return 1
  fi
  if [ -n "$key" ] && [ "$(ship_gate_key)" = "$key" ]; then
    ship_clean || return 1
    ship_gate_save "$record" "$key" || ship_error 'could not save ship-gate record'
  fi
}

ship_remote_at_head() (
  set -o pipefail
  local urls repo branch
  # Keep the final newline so extra URLs (including an empty entry) cannot be lost.
  if [ "${SHIP_APPROVER:-false}" != true ]; then
    urls=$(git remote get-url --push --all origin && printf '.') || return 1
    repo=$(identity_repository_url "${urls%$'\n.'}") || return 1
    shopt -s nocasematch
    [[ "$repo" == "$HANDOFF_REPO" ]] || return 1
  fi
  branch=$(jq -nr --arg branch "$SHIP_BRANCH" '$branch|split("/")|map(@uri)|join("/")') || return 1
  ship_read_gh api --hostname github.com "repos/$HANDOFF_REPO/git/ref/heads/$branch" 2>/dev/null |
    head -c 65537 | jq -Rse --arg head "$SHIP_HEAD" \
      'utf8bytelength<=65536 and (fromjson|.object.sha==$head)' >/dev/null 2>&1
)

ship_approver_push() (
  local token objects shallow isolated="$HANDOFF_TMP/push.git" askpass="$HANDOFF_TMP/askpass"
  local -a clean_env=(env -i "PATH=$PATH" "HOME=$HANDOFF_TMP" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null)
  objects=$(git rev-parse --path-format=absolute --git-path objects) || return 1
  shallow=$(git rev-parse --path-format=absolute --git-path shallow) || return 1
  # A separate config keeps URL rewrites, headers, credential helpers and hooks
  # from the checkout out of the transport. The scratch home also excludes .netrc.
  # Reuse the checkout's objects without copying them.
  "${clean_env[@]}" git init --quiet --bare --template= "$isolated" || return 1
  if [ -f "$shallow" ]; then cp -- "$shallow" "$isolated/shallow" || return 1; fi
  cat > "$askpass" <<'ASKPASS' || return 1
#!/bin/sh
case "$1" in
  "Password for 'https://x-access-token@github.com'"*) ;;
  *) exit 1 ;;
esac
IFS= read -r token <&3 && printf '%s\n' "$token"
ASKPASS
  chmod 700 "$askpass" || return 1
  token=$(identity_token "$SHIP_ROOT" approver --contents-write) && [ -n "$token" ] || return 5
  ship_guard "$token" || return $?
  review_run_bounded 300 group "${clean_env[@]}" "GIT_OBJECT_DIRECTORY=$objects" "GIT_ASKPASS=$askpass" GIT_TERMINAL_PROMPT=0 \
    git --git-dir="$isolated" -c credential.helper= -c credential.username=x-access-token -c http.followRedirects=false \
      push -- "https://github.com/$HANDOFF_REPO.git" "$SHIP_HEAD:refs/heads/$SHIP_BRANCH" \
      3< <(printf '%s\n' "$token") || return 1
)

ship_human_push_required() {
  ship_error "the human runs \`ship\` to push this head and open the PR"
  return 3
}

ship_push() {
  ship_read_token || return $?
  if ship_remote_at_head; then
    printf 'ship: origin already has this head.\n'
    return 0
  fi
  if [ "${SHIP_APPROVER:-false}" = true ]; then
    [ "$SHIP_PUSH_AUTHORITY" = approver ] || { ship_human_push_required; return $?; }
    ship_approver_push
    return $?
  fi
  local prompt='pushing — touch your key now'
  andon_desktop "$prompt" || true
  printf '%s\n' "$prompt"
  git push -- origin "$SHIP_HEAD:refs/heads/$SHIP_BRANCH" || return 1
}
ship_pr_list() (
  set -o pipefail
  ship_read_gh pr list --repo "$HANDOFF_REPO" --head "$SHIP_BRANCH" --state "$1" --limit 100 \
    --json number,url,headRefOid,baseRefName,isCrossRepository,title,body |
    head -c 16777217
)
ship_pr() {
  ship_read_token || return $?
  ship_pr_list open > "$HANDOFF_TMP/pr-open" || return 5
  if [ "${SHIP_ACTION:-ship}" = final-approve ]; then
    printf '[]\n' > "$HANDOFF_TMP/pr-merged" || return 5
  else ship_pr_list merged > "$HANDOFF_TMP/pr-merged" || return 5; fi
  SHIP_PR=$(jq -nc --arg repo "$HANDOFF_REPO" --arg head "$SHIP_HEAD" --arg base "$SHIP_BASE" \
    --rawfile open "$HANDOFF_TMP/pr-open" --rawfile merged "$HANDOFF_TMP/pr-merged" '
    def page:
      if utf8bytelength>16777216 then error("oversized PR listing") else fromjson end |
      if type=="array" and length<100 then . else error("invalid PR listing") end;
    [$merged | page | .[] | select(.isCrossRepository==false and .headRefOid==$head and .baseRefName==$base)
      | .merged=true] as $done |
    ($open | page | map(select(.number as $pr | all($done[]; .number!=$pr)))) + $done |
    if length==0 then null
    elif length==1 and .[0].isCrossRepository==false and
      (.[0].headRefOid|type=="string" and length==40 and test("^[a-f0-9]{40}$")) and
      (.[0].number|type)=="number" and .[0].number>0 and (.[0].number|floor)==.[0].number and
      (.[0].baseRefName|type)=="string" and (.[0].title|type)=="string" and (.[0].body|type)=="string" and
      .[0].url==("https://github.com/"+$repo+"/pull/"+(.[0].number|tostring)) then
      .[0] | .bodyIsBlank=(.body|test("^\\s*$")) | del(.body)
    else error("invalid or ambiguous PR") end' "$HANDOFF_TMP/pr-open" "$HANDOFF_TMP/pr-merged") ||
    { ship_error 'invalid or ambiguous PR listing'; return 3; }
  [ -n "$SHIP_PR" ] || return 3
  if [ "${1:-}" != defer-base-check ]; then ship_pr_check_base; fi
}
ship_pr_check_base() {
  local base
  [ "$SHIP_PR" != null ] || return 0
  base=$(printf '%s' "$SHIP_PR" | jq -r .baseRefName) || return 3
  if [ "$base" != "$SHIP_BASE" ]; then
    ship_error "PR #$(printf '%s' "$SHIP_PR" | jq -r .number) base $base differs from brief base $SHIP_BASE"
    return 3
  fi
}
ship_pr_done() { jq -e '.merged==true' <<< "$SHIP_PR" >/dev/null; }

ship_done() {
  printf 'PR #%s merged into %s.\nRun: agentic-flow clean %s\n' "$1" "$SHIP_BASE" "$SHIP_PLAN"
}

ship_human_merge() {
  printf 'Human merge: gh pr merge %s --repo %s\n' "$1" "$HANDOFF_REPO"
  printf 'After merge: agentic-flow clean %s\n' "$SHIP_PLAN"
}
ship_read_pr() ( # by number; a branch listing cannot settle a merge attempt
  set -o pipefail
  ship_read_gh api "repos/$HANDOFF_REPO/pulls/$1" | head -c 262145 |
    jq -Rsec --argjson pr "$1" --arg repo "$HANDOFF_REPO" '
      if utf8bytelength<=262144 then fromjson else error("oversized PR response") end |
      select(.number==$pr and .base.repo.full_name==$repo and
        (.base.ref|type=="string" and length>0 and length<=1024 and (test("[[:cntrl:]]")|not)) and
        (.head.sha|type=="string" and length==40 and test("^[a-f0-9]{40}$")) and
        (.state=="open" or .state=="closed") and (.merged|type=="boolean") and
        (.merged==false or .state=="closed")) |
      {head:.head.sha,base:.base.ref,state,merged}'
)

ship_merge_load() {
  SHIP_MERGES=$(set -o pipefail
    ledger_read "$SHIP_PLAN" |
      jq -c '[.[] | select(.kind=="ship" and has("merge")) | .merge] |
        group_by(.pr) | map({attempt:(.[]|select(.event=="attempt")),
          result:([.[]|select(.event=="result")]|first)})'
  ) || { ship_error 'could not read the merge ledger'; return 5; }
}

ship_merge_incidents() {
  local incidents incident
  incidents=$(jq -r '.[] | select(.result.outcome=="incident") |
    "merge incident for PR #\(.attempt.pr) (approved base \(.attempt.base))"' <<< "$SHIP_MERGES") || return 5
  [ -n "$incidents" ] || return 0
  while IFS= read -r incident; do
    ship_error "$incident"
    andon_desktop "$incident" || true
  done <<< "$incidents"
  return 1
}

ship_merge_record() {
  local pr=$1 event=$2 outcome=${3:-} file="$HANDOFF_TMP/merge-record"
  jq -n --arg plan "$SHIP_PLAN" --arg invocation "$SHIP_INVOCATION" --argjson pr "$pr" \
    --arg event "$event" --arg head "$SHIP_HEAD" --arg base "$SHIP_BASE" --arg outcome "$outcome" '
      {v:1,kind:"ship",plan:$plan,ship:"\($invocation)-\($pr)-\($event)",at:(now|floor),
       merge:({event:$event,pr:$pr,invocation:$invocation} +
        if $event=="attempt" then {head:$head,base:$base} else {outcome:$outcome} end)}' > "$file" || return 5
  ledger_ship "$SHIP_PLAN" "$file" > /dev/null
}

ship_merge_reconcile() {
  local attempt=$1 pr observed_pr current outcome=merged
  pr=$(jq -r .pr <<< "$attempt") || return 5
  ship_read_token || return $?
  current=$(ship_read_pr "$pr") && jq -e .merged <<< "$current" >/dev/null || return 0
  if ! jq -e --argjson actual "$current" '.base==$actual.base and .head==$actual.head' <<< "$attempt" >/dev/null; then
    outcome=incident
    observed_pr=$(jq -r '"\(.base) at \(.head)"' <<< "$current") || return 5
    ship_error "PR #$pr was found merged into $observed_pr"
  fi
  if ! ship_merge_record "$pr" result "$outcome"; then
    # A concurrent reader can have recorded the result while this one read GitHub.
    ship_merge_load || return $?
    ship_merge_incidents || return $?
    jq -e --argjson pr "$pr" 'any(.[]; .attempt.pr==$pr and .result!=null)' <<< "$SHIP_MERGES" >/dev/null ||
      { ship_error "merge result for PR #$pr could not be recorded"; return 5; }
    return 0
  fi
  ship_merge_load && ship_merge_incidents
}

ship_merge_start() {
  local attempt
  ship_merge_load && ship_merge_incidents || return $?
  while IFS= read -r attempt; do
    ship_merge_reconcile "$attempt" || return $?
  done < <(jq -c '.[] | select(.result==null) | .attempt' <<< "$SHIP_MERGES")
}

ship_merge_status() { # returned after an attempt is found or reserved
  local pr=$1 entry
  entry=$(jq -c --argjson pr "$pr" '.[] | select(.attempt.pr==$pr)' <<< "$SHIP_MERGES") || return 5
  [ -n "$entry" ] || { ship_error "no merge reservation found for PR #$pr"; return 5; }
  if jq -e '.result==null' <<< "$entry" >/dev/null; then
    ship_error "merge attempt for PR #$pr is unresolved. Verify its base is $SHIP_BASE before merging."
    ship_human_merge "$pr"
  elif jq -e --arg base "$SHIP_BASE" --arg head "$SHIP_HEAD" \
    '.result.outcome=="merged" and .attempt.base==$base and .attempt.head==$head' <<< "$entry" >/dev/null; then
    ship_done "$pr"
  else
    ship_error "recorded merge for PR #$pr differs from this head or base"
    return 3
  fi
}

ship_approver_merge() {
  local pr=$1 current observed_base token diagnostic attempt
  ship_read_token || return $?
  current=$(ship_read_pr "$pr") || { ship_error "could not read PR #$pr before merge"; return 5; }
  observed_base=$(jq -r .base <<< "$current") || return 5
  if [ "$observed_base" != "$SHIP_BASE" ]; then
    ship_error "PR #$pr base $observed_base differs from brief base $SHIP_BASE"
    return 3
  fi
  if ! jq -e --arg head "$SHIP_HEAD" '.head==$head' <<< "$current" >/dev/null; then
    ship_error "PR #$pr does not have the verified head $SHIP_HEAD"
    return 3
  fi
  if jq -e .merged <<< "$current" >/dev/null; then ship_done "$pr"; return 0; fi
  if [ "$(jq -r .state <<< "$current")" != open ]; then
    ship_error "PR #$pr closed before the merge"
    return 3
  fi
  token=$(identity_token "$SHIP_ROOT" approver --contents-write) && [ -n "$token" ] || return 5
  ship_guard "$token" || return $?
  if ! ship_merge_record "$pr" attempt; then
    ship_merge_load && ship_merge_incidents || return $?
    ship_merge_status "$pr"
    return $?
  fi
  diagnostic=$(HANDOFF_TOKEN=$token handoff_gh api "repos/$HANDOFF_REPO/pulls/$pr/merge" --method PUT \
    -f "sha=$SHIP_HEAD" 2>&1 >/dev/null | head -c 8192)
  if [[ "$diagnostic" =~ \(HTTP\ 4[0-9][0-9]\) ]]; then ship_error "PR #$pr merge refused: $diagnostic"; fi
  attempt=$(jq -c .merge "$HANDOFF_TMP/merge-record") || return 5
  ship_merge_reconcile "$attempt" || return $?
  ship_merge_load && ship_merge_incidents || return $?
  ship_merge_status "$pr"
}
ship_ci() {
  local listing latest
  ship_read_token || return $?
  listing=$(ship_list_runs "head_sha=$SHIP_HEAD&") || return 5
  latest=$(printf '%s' "$listing" | jq -c --arg head "$SHIP_HEAD" --arg workflow "$REVIEW_WORKFLOW" '
    .workflow_runs | if type=="array" and length<100 then . else error("invalid run listing") end |
    if all(.[];(.id|type)=="number" and .id>0 and (.id|floor)==.id and
      (.created_at|type)=="string" and (.created_at|fromdateiso8601)>0 and
      (.head_sha|type)=="string" and (.path|type)=="string") then . else error("invalid runs") end |
    map(select(.head_sha==$head and (.path|split("@")[0])==$workflow)) | sort_by(.created_at,.id) | last') || {
      ship_error 'invalid policy workflow run listing'; return 5;
    }
  [ -n "$latest" ] || return 5
  [ "$latest" != null ] || { ship_error "no run for $SHIP_HEAD yet"; return 13; }
  SHIP_RUN_ID=$(printf '%s' "$latest" | jq -r .id)
  SHIP_RUN_URL="https://github.com/$HANDOFF_REPO/actions/runs/$SHIP_RUN_ID"
  SHIP_RUN=$(ship_read_gh api "repos/$HANDOFF_REPO/actions/runs/$SHIP_RUN_ID") || return 5
  printf '%s' "$SHIP_RUN" | jq -e --arg repo "$HANDOFF_REPO" --arg head "$SHIP_HEAD" --arg workflow "$REVIEW_WORKFLOW" --argjson id "$SHIP_RUN_ID" '
    .id==$id and .repository.full_name==$repo and .head_sha==$head and (.path|split("@")[0])==$workflow and
    (.status=="queued" or .status=="in_progress" or .status=="completed" or .status=="waiting" or .status=="pending" or .status=="requested") and
    (.run_attempt|type)=="number" and .run_attempt>=1 and (.run_attempt|floor)==.run_attempt' >/dev/null || return 5
  SHIP_ATTEMPT=$(printf '%s' "$SHIP_RUN" | jq -r .run_attempt)
  [ "$(printf '%s' "$SHIP_RUN" | jq -r .status)" = completed ] || return 12
  [ "$(printf '%s' "$SHIP_RUN" | jq -r .conclusion)" = success ] || { ship_error "CI failed: $SHIP_RUN_URL attempt=$SHIP_ATTEMPT"; return 1; }
}
# Only the phase immediately after our push gets a registration grace period.
# 13 means no matching run yet; malformed responses and failed runs are fatal.
ship_wait_visibility() {
  local start rc
  start=$(date +%s)
  while :; do
    ship_pr || return $?
    if ship_pr_done; then return 0; fi
    if [ "$SHIP_PR" != null ] && [ "$(printf '%s' "$SHIP_PR" | jq -r .headRefOid)" = "$SHIP_HEAD" ]; then
      rc=0; ship_ci || rc=$?
      case "$rc" in 0|12) return 0 ;; 13) ;; *) return "$rc" ;; esac
    fi
    [ "$(( $(date +%s)-start ))" -lt 120 ] || {
      ship_error "PR head or policy CI run still not visible for $SHIP_HEAD after two minutes"; return 1;
    }
    sleep 10
  done
}

ship_wait_ci() {
  local timeout=$1 start rc elapsed delay
  start=$(date +%s)
  while :; do
    rc=0; ship_ci || rc=$?
    [ "$rc" -ne 13 ] || return 1
    if [ "$rc" -ne 12 ]; then return "$rc"; fi
    elapsed=$(( $(date +%s)-start ))
    delay=10
    # Timeouts longer than 18 digits cannot expire within the wall-clock range.
    if [ "${#timeout}" -le 18 ]; then
      [ "$elapsed" -lt "$timeout" ] || { ship_error "CI still running: $SHIP_RUN_URL"; return 1; }
      [ "$((timeout-elapsed))" -ge "$delay" ] || delay=$((timeout-elapsed))
    fi
    sleep "$delay"
  done
}
ship_lifecycle() {
  if [ "${SHIP_APPROVER:-false}" = true ]; then
    ship_read_token || return $?
    GH_TOKEN=$SHIP_READ_TOKEN "$SHIP_ROOT/scripts/lifecycle-status.sh" --doc "$SHIP_DOC" --phase "$1" --check --verify-evidence
    return $?
  fi
  "$SHIP_ROOT/scripts/lifecycle-status.sh" --doc "$SHIP_DOC" --phase "$1" --check --verify-evidence
}

ship_close_out() {
  if [ "${SHIP_APPROVER:-false}" = true ]; then
    ship_read_token || return $?
    GH_TOKEN=$SHIP_READ_TOKEN close_out_cmd "$@"
  else close_out_cmd "$@"; fi
}
ship_final_approve() {
  local file=$1 note='' tracker rc=0 pr marker
  [ "$SHIP_PR" != null ] && [ "$(printf '%s' "$SHIP_PR" | jq -r .headRefOid)" = "$SHIP_HEAD" ] || return 3
  ship_ci || { rc=$?; [ "$rc" -eq 5 ] && return 5; return 3; }
  [ -z "$file" ] || { [ -f "$file" ] && [ "$(wc -c < "$file")" -le 240000 ] || return 2; note=$(cat "$file") || return 2; }
  tracker=$(sed -n 's/^- \*\*Tracking issue:\*\* url=//p' "$SHIP_DOC")
  case "$tracker" in "https://github.com/$HANDOFF_REPO/issues/"*) tracker=${tracker##*/} ;; *) return 3 ;; esac
  [[ "$tracker" =~ ^[1-9][0-9]*$ ]] || return 3
  handoff_identity reviewer || return $?
  pr=$(printf '%s' "$SHIP_PR" | jq -r .number)
  marker="agentic-flow-review: status=approved; pr=$pr; head=$SHIP_HEAD; run=$SHIP_RUN_URL; attempt=$SHIP_ATTEMPT; role=reviewer"
  journal_summary "$note" > "$HANDOFF_TMP/final-result" || return 5
  journal_render final-approve "PR #$pr — ${SHIP_HEAD:0:12} · attempt $SHIP_ATTEMPT" "$marker" \
    "Role: reviewer · [CI run]($SHIP_RUN_URL)" '' "$HANDOFF_TMP/final-result" > "$HANDOFF_TMP/final-comment" || return $?
  handoff_comment "$tracker" "$HANDOFF_TMP/final-comment"
}
ship_commit_close_out() {
  local closer=$1 dest="docs/done/${SHIP_DOC##*/}" staged head tracking untracked path
  local -a paths=(docs/README.md "$dest" "$SHIP_DOC")
  staged=$(git write-tree) || return 1
  close_out_inventories "$SHIP_ROOT" "$SHIP_HEAD" "$SHIP_DOC" "$dest" "$HANDOFF_TMP/inventories" || return 1
  git diff --cached --name-only --no-renames -z > "$HANDOFF_TMP/staged-paths" || return 1
  while IFS= read -r -d '' path; do
    case "$path" in
      docs/README.md|"$dest"|"$SHIP_DOC") ;;
      *)
        if ! grep -Fxq -- "$path" "$HANDOFF_TMP/inventories" ||
           ! close_out_inventory_delta "$SHIP_ROOT" "$SHIP_HEAD" "$staged" "$path" "$SHIP_DOC" "$dest" "$HANDOFF_TMP"; then
          ship_error 'staged paths differ from the prepared close-out'
          git diff --cached --name-status --no-renames >&2
          return 1
        fi
        paths+=("$path") ;;
    esac
  done < "$HANDOFF_TMP/staged-paths"
  # Compare NUL-delimited paths, including both ends of the move.
  if ! printf '%s\0' "${paths[@]}" | LC_ALL=C perl -0e 'print sort <STDIN>' | cmp -s "$HANDOFF_TMP/staged-paths" -; then
    ship_error 'staged paths differ from the prepared close-out'
    git diff --cached --name-status --no-renames >&2
    return 1
  fi
  untracked=$(git ls-files --others --exclude-standard) || return 1
  git diff --quiet && [ -z "$untracked" ] || {
    ship_error 'worktree changed during close-out preparation'; return 1;
  }
  [ "$(git write-tree)" = "$staged" ] || return 1
  tracking=$(sed -n 's/^- \*\*Tracking issue:\*\* url=//p' "$dest")
  [[ "$tracking" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/[1-9][0-9]*$ ]] || return 1
  # The nested commit does not pass through the agent's PreToolUse hook.
  # Run the same staged scan here before invoking the configured wrapper.
  printf '%s\n' '{"tool_input":{"command":"git commit"}}' |
    "$SHIP_ROOT/scripts/hooks/scan-secrets.sh" || return 1
  if ! GIT_LITERAL_PATHSPECS=1 "$closer" commit -m "Close out $SHIP_TITLE." \
      -m "Record the approved steps and prepare the plan for final review on $tracking." -- "${paths[@]}"; then
    ship_error "close-out commit failed with $closer; prepared paths:"
    printf '  %s\n' "${paths[@]}" >&2
    return 1
  fi
  head=$(git rev-parse HEAD) || return 1
  if [ "$(git rev-list --parents -n 1 "$head")" != "$head $SHIP_HEAD" ] ||
     [ "$(git rev-parse "$head^{tree}")" != "$staged" ]; then
    ship_error 'closer did not create one commit matching the prepared index'
    return 1
  fi
  SHIP_DOC=$dest SHIP_HEAD=$head
  ship_clean
}

ship_pr_body() {
  local source="docs/inprogress/${SHIP_DOC##*/}" title goal
  ship_read_token || return $?
  if [ "${SHIP_APPROVER:-false}" = true ]; then
    GH_TOKEN=$SHIP_READ_TOKEN close_out_load "$SHIP_ROOT" "$SHIP_DOC" "$HANDOFF_TMP" || return $?
  else close_out_load "$SHIP_ROOT" "$SHIP_DOC" "$HANDOFF_TMP" || return $?; fi
  git merge-base --is-ancestor "$CLOSE_REV" "$SHIP_HEAD" &&
    git show "$CLOSE_REV:$source" > "$HANDOFF_TMP/approved-doc" || return 3
  git show "$SHIP_HEAD:$SHIP_DOC" > "$HANDOFF_TMP/shipped-doc" || return 3
  [ "$(brief_normalize < "$HANDOFF_TMP/approved-doc" | git hash-object --stdin)" = \
    "$(brief_normalize < "$HANDOFF_TMP/shipped-doc" | git hash-object --stdin)" ] || {
    ship_error 'closed document differs from the approved brief'; return 3;
  }
  title=$(awk '/^# / {print substr($0,3); exit}' "$HANDOFF_TMP/approved-doc")
  goal=$(awk '/^# / {exit} /^> / && !/^> \*\*(Type|Assurance):\*\*/ {print substr($0,3); exit}' "$HANDOFF_TMP/approved-doc")
  printf '%s\n' "$CLOSE_SPEC" > "$HANDOFF_TMP/pr-spec" || return 5
  jq -Rn --arg title "${title:-$SHIP_TITLE}" --arg goal "$goal" --arg repo "https://github.com/$HANDOFF_REPO" \
    --arg rev "$CLOSE_REV" --arg source "$source" --arg target "$CLOSE_TARGET" --slurpfile spec "$HANDOFF_TMP/pr-spec" '
    {pull_request:{title:$title,goal:$goal,brief:($repo+"/blob/"+$rev+"/"+$source),
      issue_root:($repo+"/issues"),tracker:($repo+"/issues/"+$target),
      steps:[inputs | split("\t") as $row | {
        title:($spec[0].steps[] | select(.id==$row[0]) | .title),
        issue:$row[1],head:$row[2],bounces:($row[4]|tonumber)
      }]}}' "$HANDOFF_TMP/steps" | journal_render_pr > "$HANDOFF_TMP/pr-body"
}

ship_adopt_pr() {
  local number same_title blank rc=0 HANDOFF_TOKEN=${HANDOFF_TOKEN:-}
  IFS=$'\t' read -r number same_title blank < <(
    printf '%s' "$SHIP_PR" | jq -r --arg title "$SHIP_TITLE" '[.number, .title==$title, .bodyIsBlank] | @tsv') || return 3
  if [ "$same_title" != true ]; then
    ship_error "warning: PR #$number title differs from the brief title"
  fi
  if [ "$blank" = true ]; then
    ship_pr_body || rc=$?
    if [ "$rc" -ne 0 ]; then
      if [ "${SHIP_APPROVER:-false}" = true ] && [ "$rc" -eq 5 ]; then return 5; fi
      ship_error "warning: could not generate a body for PR #$number; continuing"
      return 0
    fi
    # Rendering reads the journal. Check the target and body again before editing.
    ship_pr || return $?
    if ship_pr_done; then return 0; fi
    if [ "$(printf '%s' "$SHIP_PR" | jq -r .number)" != "$number" ]; then
      ship_error "PR #$number is no longer the open PR for $SHIP_BRANCH"
      return 3
    fi
    blank=$(printf '%s' "$SHIP_PR" | jq -r .bodyIsBlank)
  fi
  if [ "$blank" != true ]; then
    printf 'PR #%s: kept existing body\n' "$number"
  else
    if [ "${SHIP_APPROVER:-false}" = true ]; then handoff_identity approver || return $?; fi
    if handoff_gh pr edit "$number" --repo "$HANDOFF_REPO" --body-file "$HANDOFF_TMP/pr-body" >/dev/null; then
      printf 'PR #%s: wrote generated body\n' "$number"
    else
      ship_error "warning: could not write generated body for PR #$number; continuing"
    fi
  fi
}

ship_create_pr() (
  if [ "${SHIP_APPROVER:-false}" = true ]; then handoff_identity approver || return $?; fi
  handoff_gh pr create --repo "$HANDOFF_REPO" --head "$SHIP_BRANCH" --base "$SHIP_BASE" \
    --title "$SHIP_TITLE" --body-file "$HANDOFF_TMP/pr-body" || return 5
)

ship_tracker_phase() (
  local tracking HANDOFF_TOKEN
  case "$SHIP_DOC" in docs/done/*) ;; *) printf 'active\n'; return 0 ;; esac
  tracking=$(sed -n 's/^- \*\*Tracking issue:\*\* url=//p' "$SHIP_DOC")
  case "$tracking" in "https://github.com/$HANDOFF_REPO/issues/"*) ;; *) return 3 ;; esac
  tracking=${tracking#"https://github.com/$HANDOFF_REPO/issues/"}
  [[ "$tracking" =~ ^[1-9][0-9]{0,9}$ ]] || return 3
  ship_read_token || return $?
  HANDOFF_TOKEN=${SHIP_READ_TOKEN:-}
  handoff_read "$tracking" || return $?
  case "$JOURNAL_TOPOLOGY" in tracker|work-standard) ;; *) return 3 ;; esac
  if [ "$(jq -r .state <<< "$HANDOFF_REPLAY")" = closed ]; then
    # A previous run may have posted the close before projecting it onto the issue.
    if [ "$(jq -r .state <<< "$HANDOFF_ISSUE")" = OPEN ]; then printf 'repair:%s\n' "$tracking"
    else printf 'closed\n'; fi
  else printf 'active\n'; fi
)

ship_pre_merge() {
  local phase=$1 pr rc ref count=0
  if [ "$SHIP_PR" = null ] || ! jq -e --arg head "$SHIP_HEAD" '.headRefOid==$head' <<< "$SHIP_PR" >/dev/null; then
    ship_error "no PR for the verified head $SHIP_HEAD"
    return 3
  fi
  pr=$(jq -r .number <<< "$SHIP_PR") || return 5
  case "$phase" in repair:*)
    (
      if [ "${SHIP_APPROVER:-false}" = true ]; then handoff_identity approver || return $?; fi
      handoff_project "${phase#repair:}"
    ) || return $? ;;
  esac
  ship_lifecycle pre-merge || {
    rc=$?
    if [ "${SHIP_APPROVER:-false}" = true ] && [ "$rc" -eq 5 ]; then return 5; fi
    return 1
  }
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    git update-ref -d "$ref" || return 1
    count=$((count+1))
  done < <(git for-each-ref --format='%(refname)' "refs/agentic-flow/salvage/$SHIP_PLAN/")
  printf 'Deleted %s salvage refs.\n' "$count"
  if [ "${SHIP_APPROVER:-false}" = true ] && [ "$SHIP_MERGE_AUTHORITY" = approver ] &&
    [ "$SHIP_BASE" != "$SHIP_DEFAULT_BRANCH" ]; then
    ship_approver_merge "$pr"
  else
    ship_human_merge "$pr"
  fi
}

ship_run() {
  local wait_review=$1 phase start rc closer
  if ship_pr_done; then ship_done "$(jq -r .number <<< "$SHIP_PR")"; return 0; fi
  ship_clean || return 1
  phase=$(ship_tracker_phase) || return $?
  if [ "$phase" != active ]; then ship_pre_merge "$phase"; return $?; fi
  if [ "$SHIP_PR" != null ]; then ship_adopt_pr || return $?; fi
  if ship_pr_done; then ship_done "$(jq -r .number <<< "$SHIP_PR")"; return 0; fi
  case "$SHIP_DOC" in docs/inprogress/*)
    if [ "$SHIP_PR" != null ]; then
      ship_close_out prep "$SHIP_DOC" --pr "$(printf '%s' "$SHIP_PR" | jq -r .url)" || return $?
      printf 'commit the staged close-out, then run %s again\n' "${SHIP_ACTION:-ship}"
      return 0
    fi
    ship_close_out prep "$SHIP_DOC" || return $?
    closer=${AGENTIC_CLOSER_COMMIT-$(command -v git-claude || true)}
    if [ -z "$closer" ]; then
      printf 'commit the staged close-out, then run %s again\n' "${SHIP_ACTION:-ship}"
      return 0
    fi
    ship_commit_close_out "$closer" || return $?
    ;;
  esac
  if [ "$SHIP_PR" = null ]; then ship_pr_body || return $?; fi
  ship_clean || return 1
  # The project gate runs its own tests and does not participate in App handoffs.
  if [ "${SHIP_APPROVER:-false}" = true ]; then
    (unset AGENTIC_REQUIRE_IDENTITY; ship_gate) || return 1
  else ship_gate || return 1; fi
  ship_clean || return 1
  ship_push || return $?
  if [ "$SHIP_PR" = null ]; then ship_create_pr || return $?; fi
  ship_wait_visibility || return $?
  if ship_pr_done; then ship_done "$(jq -r .number <<< "$SHIP_PR")"; return 0; fi
  ship_wait_ci "$SHIP_CI_TIMEOUT" || return $?
  start=$(date +%s)
  while :; do
    rc=0; ship_lifecycle close-out > "$HANDOFF_TMP/lifecycle" 2>&1 || rc=$?
    cat "$HANDOFF_TMP/lifecycle"
    if [ "$rc" -eq 0 ] && grep -Eq '^READY[[:space:]]' "$HANDOFF_TMP/lifecycle"; then break; fi
    if [ "${SHIP_APPROVER:-false}" = true ] && [ "$rc" -eq 5 ]; then return 5; fi
    grep -q '^NEEDS-REVIEW ' "$HANDOFF_TMP/lifecycle" || return 1
    printf 'final-head approval needed: head=%s run=%s attempt=%s; markers for another head or attempt are stale.\nThe reviewer runs: agentic-flow final-approve %s\n' "$SHIP_HEAD" "$SHIP_RUN_URL" "$SHIP_ATTEMPT" "$SHIP_DOC"
    [ "$wait_review" = true ] && [ "$(( $(date +%s)-start ))" -lt 3600 ] || return 11
    sleep 10
    ship_pr || return $?
    if ship_pr_done; then ship_done "$(jq -r .number <<< "$SHIP_PR")"; return 0; fi
    [ "$(printf '%s' "$SHIP_PR" | jq -r .headRefOid)" = "$SHIP_HEAD" ] || return 1
    ship_ci || { ship_error "CI changed while waiting for review: $SHIP_RUN_URL"; return 1; }
  done
  ship_close_out finish "$SHIP_DOC" || return $?
  ship_pre_merge closed
}
ship_dispatch() (
  set +x
  local SHIP_ACTION=${1:-} doc=${2:-} wait_review=false check_guard=false file='' tmp approval spec moved SHIP_CI_TIMEOUT SHIP_FORCE_GATE=false
  [ "$#" -ge 2 ] || return 2; shift 2
  while [ "$#" -gt 0 ]; do
    case "$SHIP_ACTION:$1" in ship:--wait-review) wait_review=true; shift ;;
      ship:--force-gate) SHIP_FORCE_GATE=true; shift ;;
      approver-ship:--check-guard) [ "$check_guard" = false ] || return 2; check_guard=true; shift ;;
      final-approve:--body-file) [ "$#" -ge 2 ] || return 2; file=$2; shift 2 ;; *) return 2 ;; esac
  done
  if [ "$SHIP_ACTION" != final-approve ] && [ "$check_guard" = false ]; then
    SHIP_CI_TIMEOUT=${AGENTIC_SHIP_CI_TIMEOUT-3600}
    if ! [[ "$SHIP_CI_TIMEOUT" =~ ^0*[1-9][0-9]*$ ]]; then
      ship_error 'AGENTIC_SHIP_CI_TIMEOUT must be a positive integer'
      return 2
    fi
    SHIP_CI_TIMEOUT=${SHIP_CI_TIMEOUT#"${SHIP_CI_TIMEOUT%%[!0]*}"}
  fi
  local SHIP_ROOT SHIP_DOC SHIP_BRANCH SHIP_BASE SHIP_PLAN SHIP_TITLE SHIP_HEAD SHIP_PR SHIP_RUN SHIP_RUN_ID SHIP_RUN_URL SHIP_ATTEMPT
  local SHIP_APPROVER=false SHIP_READ_TOKEN='' SHIP_READ_AT=0 SHIP_DEFAULT_BRANCH='' SHIP_GUARD_RULESET
  local SHIP_PUSH_AUTHORITY SHIP_MERGE_AUTHORITY SHIP_INVOCATION SHIP_MERGES pr
  SHIP_ROOT=$(git rev-parse --show-toplevel) || return 3
  cd "$SHIP_ROOT" || return 3
  case "$doc" in docs/inprogress/*.md|docs/done/*.md) ;; *) return 2 ;; esac
  case "$doc" in *'/../'*|*'/./'*|*'//'*|*[!A-Za-z0-9_./-]*) return 2 ;; esac
  if [ ! -f "$doc" ]; then
    moved="docs/done/${doc##*/}"; [ -f "$moved" ] || return 3; doc=$moved
  fi
  [ ! -L "$doc" ] || return 3
  SHIP_DOC=$doc
  approval=$(brief_approval "$doc") || return 3
  spec=$(brief_parse "$doc" "$doc" "${approval%%$'\t'*}") || return 3
  SHIP_BRANCH=$(printf '%s' "$spec" | jq -r .branch)
  SHIP_BASE=$(printf '%s' "$spec" | jq -r '.base//"main"')
  git check-ref-format "refs/heads/$SHIP_BRANCH" && git check-ref-format "refs/heads/$SHIP_BASE" || return 3
  SHIP_PLAN=$(printf '%s' "$spec" | jq -r .id)
  SHIP_TITLE=$(awk '/^# / {sub(/^# (Feature|Security Review) — /,""); sub(/^# /,""); print; exit}' "$doc")
  [ -n "$SHIP_TITLE" ] || SHIP_TITLE=$(printf '%s' "$spec" | jq -r '.tracking.title//.steps[0].title')
  [ "$(git symbolic-ref --short HEAD)" = "$SHIP_BRANCH" ] || return 3
  SHIP_HEAD=$(git rev-parse HEAD) || return 3
  workflow_load "$SHIP_ROOT" && read_review_policy "$SHIP_ROOT" || return 3
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/agentic-ship.XXXXXX") || return 5
  trap 'rm -rf "$tmp"' EXIT
  HANDOFF_ROOT=$SHIP_ROOT HANDOFF_TMP=$tmp HANDOFF_PLAN=$SHIP_PLAN HANDOFF_TOKEN=''
  HANDOFF_REPO=$(identity_repository "$SHIP_ROOT") || return 3
  SHIP_INVOCATION="ship-$$-$(date +%s)-$(printf '%s' "${tmp##*.}" | tr '[:upper:]' '[:lower:]')"
  case "$SHIP_ACTION" in final-approve) ship_pr && ship_final_approve "$file" ;; ship)
    ledger_init "$SHIP_ROOT" || return 5
    jq -n --arg plan "$SHIP_PLAN" --arg ship "$SHIP_INVOCATION" '{v:1,kind:"ship",plan:$plan,ship:$ship,at:(now|floor)}' > "$tmp/touch"
    ledger_ship "$SHIP_PLAN" "$tmp/touch" >/dev/null || return 5
    ship_pr || return $?
    ship_run "$wait_review" ;;
  approver-ship)
    SHIP_APPROVER=true
    if [ "$check_guard" = false ]; then ledger_init "$SHIP_ROOT" || return 5; fi
    ship_approver_start "$check_guard" || return $?
    [ "$check_guard" = false ] || return 0
    ship_pr defer-base-check || return $?
    if [ "$SHIP_PR" != null ]; then
      pr=$(jq -r .number <<< "$SHIP_PR") || return 5
      if jq -e --argjson pr "$pr" 'any(.[]; .attempt.pr==$pr)' <<< "$SHIP_MERGES" >/dev/null; then
        ship_merge_status "$pr"; return $?
      fi
      if ship_pr_done; then ship_done "$pr"; return 0; fi
    else
      pr=$(jq -r --arg head "$SHIP_HEAD" --arg base "$SHIP_BASE" '
        [.[] | select(.attempt.head==$head and .attempt.base==$base)] |
        if length>1 then error("ambiguous merge records") else .[0].attempt.pr // empty end' <<< "$SHIP_MERGES") || return 5
      if [ -n "$pr" ]; then ship_merge_status "$pr"; return $?; fi
    fi
    ship_pr_check_base || return $?
    ship_approver_authority || return $?
    if [ "$SHIP_PUSH_AUTHORITY" = human ] && { [ "$SHIP_PR" = null ] || ! ship_remote_at_head; }; then
      ship_human_push_required; return $?
    fi
    ship_run false ;;
  *) return 2 ;; esac
)

ship_cmd() {
  local action=${1:-} rc=0
  ship_dispatch "$@" || rc=$?
  if [ "$action" = ship ]; then
    case "$rc" in 0|2|5|11) ;; *) rc=1 ;; esac
  elif [ "$action" = approver-ship ]; then
    case "$rc" in 0|2|3|5|11) ;; *) rc=1 ;; esac
  fi
  return "$rc"
}
