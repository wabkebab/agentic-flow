#!/usr/bin/env bash
# self-test.sh — offline regression checks for the agentic-flow scaffold.
#
# --full runs every group in the scaffold source (scripts/export.sh present). In an
# exported project it runs local groups, adding scaffold groups on payload-destination
# changes against the integration base (or when Git cannot compute that changed set).
# --full --all-groups forces every group. --jobs or AGENTIC_TEST_JOBS sets the
# full-run worker limit, capped at the available CPUs. --fast runs the smoke gate.
# agentic-flow-capability: budget-ack v1
set -euo pipefail

case $0 in */*) self_dir=${0%/*} ;; *) self_dir=. ;; esac
ROOT=$(cd "$self_dir/.." && pwd -P)
# Exported checks use the same recorded adapter selection as doctor and the shell gate.
# The scaffold has no installation record and checks every source adapter.
# shellcheck disable=SC1091 # This library is part of the installed harness.
if [ -f "$ROOT/scripts/lib/payload-apply.sh" ]; then
  . "$ROOT/scripts/lib/payload-apply.sh"
fi
if [ -f "$ROOT/.agentic-flow-installation" ] && command -v payload_resolve_installation >/dev/null 2>&1; then
  payload_resolve_installation "$ROOT" "$ROOT/config/payload.tsv"
else
  PAYLOAD_ACTIVE_SCOPES="core claude codex opencode ci docs"
fi
active_scope() { case " $PAYLOAD_ACTIVE_SCOPES " in *" $1 "*) return 0 ;; esac; return 1; }
SELF_TEST_MODE=fast
ONLY_GROUP=""
SHIP_GATE=0
ALL_GROUPS=0
JOBS_SET=0
REQUESTED_JOBS=""
SCENARIO_SET=0
SCENARIOS=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --fast)
      SELF_TEST_MODE=fast
      shift
      ;;
    --ship-gate)
      SHIP_GATE=1
      shift
      ;;
    --full)
      SELF_TEST_MODE=full
      shift
      ;;
    --all-groups)
      ALL_GROUPS=1
      shift
      ;;
    --jobs)
      [ "$#" -ge 2 ] || { echo "error: --jobs requires a positive integer" >&2; exit 2; }
      JOBS_SET=1
      REQUESTED_JOBS="$2"
      shift 2
      ;;
    --only)
      [ "$#" -ge 2 ] || { echo "error: --only requires a group" >&2; exit 2; }
      ONLY_GROUP="$2"
      shift 2
      ;;
    --scenario)
      [ "$#" -ge 2 ] || { echo "error: --scenario requires tags" >&2; exit 2; }
      SCENARIO_SET=1
      SCENARIOS="$2"
      shift 2
      ;;
    -h|--help)
      echo "usage: $0 [--ship-gate|--fast|--full [--jobs N] [--all-groups]|--only export|contracts|hooks|plan-to-issues|lifecycle|upgrade|stations|controller] [--scenario TAG[,TAG] (controller: launch,ledger,recovery,boundary,failure,limits,ship,andon,status; stations: launch,packet,verify,handoff; upgrade: uninstall)]" >&2
      exit 0
      ;;
    *)
      echo "unknown flag: $1" >&2
      exit 2
      ;;
  esac
done
if [ "$JOBS_SET" = 1 ]; then
  [ "$SELF_TEST_MODE" = full ] && [ -z "$ONLY_GROUP" ] && [ "$SHIP_GATE" = 0 ] \
    || { echo 'error: --jobs requires --full' >&2; exit 2; }
elif [ "$SELF_TEST_MODE" = full ] && [ -z "$ONLY_GROUP" ]; then
  REQUESTED_JOBS=${AGENTIC_TEST_JOBS:-}
fi
if [ "$JOBS_SET" = 1 ] || [ -n "$REQUESTED_JOBS" ]; then
  case "$REQUESTED_JOBS" in
    *[!0-9]*) echo 'error: self-test jobs must be a positive integer' >&2; exit 2 ;;
  esac
  REQUESTED_JOBS=${REQUESTED_JOBS#"${REQUESTED_JOBS%%[!0]*}"}
  [ -n "$REQUESTED_JOBS" ] || { echo 'error: self-test jobs must be a positive integer' >&2; exit 2; }
fi
# Use the historical serial order for the full run and its log report.
SELF_TEST_GROUPS="export contracts upgrade hooks plan-to-issues lifecycle stations controller"
# Groups inspecting installed contracts/wiring stay local; fixture regressions are scaffold.
SELF_TEST_GROUP_SCOPES="export:scaffold contracts:local hooks:local plan-to-issues:scaffold lifecycle:scaffold upgrade:scaffold stations:scaffold controller:scaffold"
# GROUP SCOPE VALIDATION BEGIN: also runs in --fast, before any fixtures.
scope_seen=" "
for scope_entry in $SELF_TEST_GROUP_SCOPES; do
  scope_group=${scope_entry%%:*}
  scope_kind=${scope_entry#*:}
  case " $SELF_TEST_GROUPS " in
    *" $scope_group "*) ;;
    *) echo "self-test failed: scope for unknown group: $scope_group" >&2; exit 1 ;;
  esac
  case "$scope_kind" in
    local|scaffold) ;;
    *) echo "self-test failed: invalid scope: $scope_entry" >&2; exit 1 ;;
  esac
  case "$scope_seen" in
    *" $scope_group "*) echo "self-test failed: duplicate scope: $scope_group" >&2; exit 1 ;;
  esac
  scope_seen="$scope_seen$scope_group "
done
for scope_group in $SELF_TEST_GROUPS; do
  case "$scope_seen" in
    *" $scope_group "*) ;;
    *) echo "self-test failed: missing scope: $scope_group" >&2; exit 1 ;;
  esac
done
# GROUP SCOPE VALIDATION END
GROUPS_RAN=" "
case " $SELF_TEST_GROUPS " in
  *" $ONLY_GROUP "*) ;;
  *) [ -z "$ONLY_GROUP" ] || { echo "unknown self-test group: $ONLY_GROUP" >&2; exit 2; } ;;
esac
# SCENARIO DISPATCH BEGIN: validate before fixtures or group checks run.
# Order tags by the first block that uses each tag in the serial runner.
CONTROLLER_SCENARIOS="launch ship andon ledger recovery boundary failure limits status"
CONTROLLER_BLOCKS="timing:launch ship:ship andon:andon launch:launch ledger:ledger recovery:recovery boundary:boundary failure:failure limits:limits status:status"
STATIONS_SCENARIOS="launch verify handoff packet"
STATIONS_BLOCKS="watchdogs:launch cache:verify slice:launch journal:handoff cli:handoff interrupt:verify red-first:verify packet:packet closeout:handoff settings:launch"
UPGRADE_SCENARIOS="uninstall"
UPGRADE_BLOCKS="uninstall:uninstall"
SCENARIO_BLOCKS_RAN=" "
SCENARIO_TAGS=""
if [ "$SCENARIO_SET" = 1 ]; then
  case "$ONLY_GROUP" in
    controller) SCENARIO_TAGS=$CONTROLLER_SCENARIOS ;;
    stations) SCENARIO_TAGS=$STATIONS_SCENARIOS ;;
    upgrade) SCENARIO_TAGS=$UPGRADE_SCENARIOS ;;
    *) echo 'error: --scenario requires --only controller, stations or upgrade' >&2; exit 2 ;;
  esac
  case "$SCENARIOS" in
    ''|,*|*,|*,,*) echo 'error: --scenario requires a nonempty comma-separated selection' >&2; exit 2 ;;
  esac
  scenario_rest=$SCENARIOS
  while [ -n "$scenario_rest" ]; do
    scenario=${scenario_rest%%,*}
    case "$scenario" in
      *[!a-z]*) echo "unknown $ONLY_GROUP scenario: $scenario" >&2; exit 2 ;;
    esac
    case " $SCENARIO_TAGS " in
      *" $scenario "*) ;;
      *) echo "unknown $ONLY_GROUP scenario: $scenario" >&2; exit 2 ;;
    esac
    case "$scenario_rest" in *,*) scenario_rest=${scenario_rest#*,} ;; *) break ;; esac
  done
fi
# SCENARIO DISPATCH END
TMPDIR_ROOT=$(cd "${TMPDIR:-/tmp}" && pwd -P) # Physical path: fixtures compare against git toplevel.
TMP=$(mktemp -d "$TMPDIR_ROOT/agentic-flow-test.XXXXXX")
SHARD_DIR=${AGENTIC_SELF_TEST_SHARD_DIR:-}
unset AGENTIC_SELF_TEST_SHARD_DIR
LOCAL_EVENTS="${SHARD_DIR:-$TMP}/local-events"
: > "$LOCAL_EVENTS"
REPORT_EVENTS=${AGENTIC_MEASURE_EVENTS:-}
# shellcheck disable=SC2034 # Shared with independently linted test groups.
PROJECT_TOKEN="$(printf '{%sPROJECT_NAME}%s' '{' '}')"
# Matches only real scaffold placeholders (double-brace UPPER_SNAKE), not the
# dollar-brace expression syntax that shipped docs quote when documenting CI workflows.
# Built with printf so this file never contains a literal placeholder to self-match.
# shellcheck disable=SC2034 # Shared with independently linted test groups.
TOKEN_RE="$(printf '{%s[A-Z][A-Z0-9_]*}%s' '{' '}')"
# TIMING BEGIN: separate from cost events; disabled runs do no clock/file work.
TEST_TIMING=0
case "${AGENTIC_TEST_TIMING:-}" in
  ''|*[!0-9]*) ;;
  *) case "$AGENTIC_TEST_TIMING" in *[1-9]*) TEST_TIMING=1 ;; esac ;;
esac
if [ "$TEST_TIMING" = 1 ]; then
  TEST_TIMING_EVENTS="$TMP/timing"
  : > "$TEST_TIMING_EVENTS"
fi

test_timing_begin() { # <block|call|reset> <name> [caller depth]
  [ "$TEST_TIMING" = 1 ] || return 0
  local depth=${3:-0}
  printf 'begin\t%s\t%s\t%s\t%s:%s\n' "$SECONDS" "$1" "$2" \
    "${BASH_SOURCE[$((depth+1))]}" "${BASH_LINENO[$depth]}" >> "$TEST_TIMING_EVENTS"
}

test_timing_end() { # Preserve the last command's status and its errexit context.
  local status=$?
  if [ "$TEST_TIMING" = 1 ]; then
    printf 'end\t%s\n' "$SECONDS" >> "$TEST_TIMING_EVENTS"
  fi
  return "$status"
}

test_timing_report() {
  [ "$TEST_TIMING" = 1 ] || return 0
  [ -s "$TEST_TIMING_EVENTS" ] || return 0
  # Begin records survive a failing subshell or exit; unfinished spans end here.
  awk -F '\t' -v now="$SECONDS" '
    $1=="begin" { n++; stack[++depth]=n; started[n]=$2; kind[n]=$3; name[n]=$4; site[n]=$5 }
    $1=="end" { elapsed[stack[depth]]=$2-started[stack[depth]]; done[stack[depth]]=1; depth-- }
    END {
      for (i=1; i<=n; i++) {
        seconds=(done[i] ? elapsed[i] : now-started[i])
        if (kind[i]=="block") printf "block %s: %d seconds%s\n", name[i], seconds, (done[i] ? "" : " (incomplete)")
        if (kind[i]=="reset") { resets++; reset_seconds+=seconds }
        if (kind[i]=="call") { calls++; times[calls]=seconds; sites[calls]=site[i] }
      }
      print "slowest c4_run/c5_run calls (seconds file:line):"
      # Only 15 selections, regardless of how many calls the suite adds.
      for (rank=1; rank<=15 && rank<=calls; rank++) {
        best=0
        for (i=1; i<=calls; i++) if (!used[i] && (!best || times[i]>times[best])) best=i
        printf "%d %s\n", times[best], sites[best]; used[best]=1
      }
      printf "resets: %d calls, %d seconds total (includes nested resets)\n", resets, reset_seconds
    }
  ' "$TEST_TIMING_EVENTS" >&2
}
# TIMING END

# Shards run in their own sessions, so a signal to the runner must reach them here.
SHARD_PIDS=()
stop_live_shards() {
  local pid
  for pid in ${SHARD_PIDS[@]+"${SHARD_PIDS[@]}"}; do
    if [ "$pid" != 0 ]; then kill_shard_group "$pid"; fi
  done
}

finish_self_test() {
  local status=$?
  stop_live_shards
  test_timing_report
  if [ -z "$SHARD_DIR" ] && [ -s "$TMP/budget-overruns" ]; then
    if budget_publish_overruns "$ROOT" "$TMP/budget-overruns"; then
      printf '%s budget overruns recorded as warnings\n' "$(awk 'END {print NR}' "$TMP/budget-overruns")"
    else
      echo 'self-test warning: could not record budget overruns in the Git common directory' >&2
    fi
  fi
  rm -rf "$TMP"
  return "$status"
}
trap finish_self_test EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ -n "$SHARD_DIR" ]; then
  export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/config-home"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME"
  shared_snapshot="${SHARD_DIR%/*}/source-snapshot"
  if [ -d "$shared_snapshot" ]; then SOURCE_SNAPSHOT="$shared_snapshot"; fi
fi

# Keep per-process cost evidence even when no external report was requested.
# An external report also receives nested self-test events.
measure_event() {
  if [ "${AGENTIC_MEASURE_EVENTS:-}" = "$REPORT_EVENTS" ]; then
    printf '%s\n' "$1" >> "$LOCAL_EVENTS"
  fi
  if [ -n "${AGENTIC_MEASURE_EVENTS:-}" ]; then
    printf '%s\n' "$1" >> "$AGENTIC_MEASURE_EVENTS"
  fi
}

measure_copy() { # <cp arguments, after a successful cp>
  local recursive=0 options=1 arg source i
  local -a paths=()
  for arg in "$@"; do
    if [ "$options" -eq 1 ]; then
      case "$arg" in
        --) options=0; continue ;;
        --recursive|--archive) recursive=1; continue ;;
        --*) continue ;;
        -*)
          case "$arg" in *[Rra]*) recursive=1 ;; esac
          continue ;;
      esac
    fi
    paths+=( "$arg" )
  done
  # The final path is the destination. Count every source, including both
  # operands of `cp a b dir/` and each source tree of a recursive copy.
  for ((i=0; i<${#paths[@]}-1; i++)); do
    source=${paths[$i]}
    if [ "$recursive" -eq 1 ] && [ -d "$source" ]; then
      measure_event fixture_tree_copy
      find "$source" -type f -print | while IFS= read -r arg; do
        measure_event fixture_file_copy
      done
    else
      measure_event fixture_file_copy
    fi
  done
}

cp() {
  command cp "$@" || return $?
  measure_copy "$@"
}

# A red-first overlay can contain only the dispatcher and contracts tests.
# Fail as an assertion before sourcing an absent split dependency.
if [ ! -f "$ROOT/scripts/tests/helpers.sh" ]; then
  echo 'self-test failed: missing self-test helper file: scripts/tests/helpers.sh' >&2
  exit 1
fi
# shellcheck source=scripts/tests/helpers.sh
. "$ROOT/scripts/tests/helpers.sh"
# shellcheck source=scripts/lib/budget.sh
. "$ROOT/scripts/lib/budget.sh"

run_budget=$(budget_resolve "$ROOT" ${SHARD_DIR:+--shard}) || fail 'could not resolve test budget policy'
BUDGET_CONTEXT=$(jq -r .effective.context <<< "$run_budget")
BUDGET_WALL_MODE=$(jq -r .effective.wall_mode <<< "$run_budget")
BUDGET_WALL_SCALE=$(jq -r .effective.wall_scale <<< "$run_budget")
BUDGET_FIXTURE_MODE=$(jq -r .effective.fixtures_mode <<< "$run_budget")
BUDGET_OVERRIDES=$(jq -c .overrides <<< "$run_budget")
BUDGET_ROWS="${SHARD_DIR:-$TMP}/budget-overruns"
printf 'budget-policy: %s\n' "$(jq -r .digest <<< "$run_budget")"
if [ -z "$SHARD_DIR" ] && [ "$BUDGET_CONTEXT" = ci ] && [ "$BUDGET_WALL_MODE" = warn ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf 'wall time not enforced\n' >> "$GITHUB_STEP_SUMMARY" ||
    echo 'self-test warning: could not write wall budget mode to the step summary' >&2
fi

budget_warn() { # name, measured, limit
  printf 'self-test warning: %s measured %s, limit %s (warn)\n' "$@" >&2
  printf '%s\t%s\t%s\t%s\twarn\t%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$@" "$BUDGET_CONTEXT" >> "$BUDGET_ROWS" ||
    echo 'self-test warning: could not collect budget overrun' >&2
}

load_test_limits() { # TSV path relative to ROOT, label, expected keys, unknown-key label
  local file=$1 label=$2 keys=$3 unknown=$4
  [ -r "$ROOT/$file" ] || fail "missing $label file: $file"
  awk -F '\t' -v keys="$keys" -v file="$file" -v label="$label" -v unknown="$unknown" '
    function reject(message) {
      print "self-test failed: " message > "/dev/stderr"
      invalid=1
      exit 1
    }
    BEGIN {
      count=split(keys, order, " ")
      for (i=1; i<=count; i++) expected[order[i]]=1
    }
    /^#/ || /^$/ { next }
    NF != 2 || $2 !~ /^(0|[1-9][0-9]*)$/ || length($2)>9 {
      reject("invalid " label " at " file " line " FNR)
    }
    !($1 in expected) { reject(label " for unknown " unknown ": " $1) }
    $1 in seen { reject("duplicate " label ": " $1) }
    { seen[$1]=$2 }
    END {
      if (invalid) exit 1
      for (i=1; i<=count; i++) {
        key=order[i]
        if (!(key in seen)) reject("missing " label ": " key)
        printf " %s=%s", key, seen[key]
      }
      print " "
    }
  ' "$ROOT/$file"
}

wall_ceiling_keys() {
  local key keys="$SELF_TEST_GROUPS upgrade:upstream"
  # A focused red-first overlay has the tests but predates the ceiling and the command.
  if [ "$SCENARIO_SET" = 0 ] || [ "$ONLY_GROUP" != upgrade ] || [ -f "$ROOT/scripts/lib/uninstall.sh" ]; then
    keys="$keys upgrade:uninstall"
  fi
  for key in $CONTROLLER_SCENARIOS; do keys="$keys controller:$key"; done
  for key in $STATIONS_SCENARIOS; do keys="$keys stations:$key"; done
  printf '%s\n' "$keys"
}

# Validate against the dispatcher inventory in every mode, including make check.
load_wall_ceilings() {
  load_test_limits config/test-wall-ceilings.tsv 'wall-time ceiling' "$(wall_ceiling_keys)" 'group or tag'
}
WALL_CEILINGS=$(load_wall_ceilings) || exit 1
FIXTURE_BUDGETS=$(load_test_limits config/test-budgets.tsv 'fixture copy budget' 'fixtures.fast fixtures.full fixtures.exported' budget) || exit 1
# The source checkout maps paths to groups for the pre-push hook; adopters have no table.
if [ -x "$ROOT/scripts/git-hooks/pre-push-groups" ]; then
  "$ROOT/scripts/git-hooks/pre-push-groups" --check > /dev/null || exit 1
fi
case "$BUDGET_WALL_SCALE" in
  1|1.0) ;;
  *) WALL_CEILINGS=$(perl -MMath::BigRat -pe '
    BEGIN { $scale = Math::BigRat->new(shift @ARGV) }
    s/=(\d+)/"=" . Math::BigRat->new($1)->bmul($scale)->bceil()->as_int()/ge
  ' "$BUDGET_WALL_SCALE" <<< "$WALL_CEILINGS") || exit 1 ;;
esac

check_wall_ceiling() { # <group[:tag]> <elapsed seconds>
  local key="$1" elapsed="$2" ceiling
  ceiling=${WALL_CEILINGS#*" $key="}
  ceiling=${ceiling%% *}
  if [ "$elapsed" -gt "$ceiling" ]; then
    if [ "$BUDGET_WALL_MODE" = warn ]; then
      budget_warn "$key" "$elapsed" "$ceiling"
      return 0
    fi
    printf 'self-test failed: %s took %s seconds (ceiling: %s seconds)\n' "$key" "$elapsed" "$ceiling" >&2
    return 1
  fi
}

cost_count() { # <event-file> <event>
  awk -v event="$2" '$0 == event { n++ } END { print n+0 }' "$1"
}

fixture_budget_limit() { # fast|full|exported
  local limit=${FIXTURE_BUDGETS#*" fixtures.$1="}
  printf '%s\n' "${limit%% *}"
}

check_fixture_budget() { # fast|full|exported, measured file copies
  local key=$1 measured=$2 limit label=$1
  limit=$(fixture_budget_limit "$key")
  measure_event "fixture_budget:$key:$measured"
  [ "$measured" -gt "$limit" ] || return 0
  if [ "$BUDGET_FIXTURE_MODE" = warn ]; then
    budget_warn "fixtures.$key" "$measured" "$limit"
  else
    [ "$key" != exported ] || label='exported full'
    fail "$label mode made $measured fixture file copies; limit $limit"
  fi
}

assert_cost_budget() { # <event-file> <fast|full>
  local events="$1" mode="$2" file_copies
  file_copies=$(cost_count "$events" fixture_file_copy)
  if [ "$mode" = fast ]; then
    [ "$(cost_count "$events" source_snapshot_copy)" -eq 0 ] || fail 'fast mode built a source snapshot'
    [ "$(cost_count "$events" fixture_tree_copy)" -eq 0 ] || fail 'fast mode copied a fixture tree'
    check_fixture_budget fast "$file_copies"
  elif [ -f "$ROOT/scripts/export.sh" ]; then
    # Exported projects omit the source-only exporter and never build this
    # snapshot. The approved full-copy limits describe scaffold verification.
    [ "$(cost_count "$events" source_snapshot_copy)" -eq 1 ] || fail 'full mode did not reuse one source snapshot'
    [ "$(cost_count "$events" fixture_tree_copy)" -le 1 ] || fail 'full mode exceeded one fixture tree copy'
    check_fixture_budget full "$file_copies"
  fi
  [ "$(cost_count "$events" path_directory_scan)" -eq 0 ] || fail "$mode mode scanned PATH directories"
}

should_run() { # <group>
  # Validate the CALL SITE, not just the user's --only value. A drifted label here would
  # match nothing, so `--only <group>` would fall through to "self-test passed." having
  # asserted nothing — green for the wrong reason, on the gate AGENTS.md tells the
  # executor to run per step. GROUPS_RAN + the tail check below close the other half:
  # a group whose guard stops firing at all.
  case " $SELF_TEST_GROUPS " in
    *" $1 "*) ;;
    *) fail "unknown self-test group at call site: $1" ;;
  esac
  if [ -n "$ONLY_GROUP" ]; then
    [ "$ONLY_GROUP" = "$1" ] || return 1
  elif [ "$SELF_TEST_MODE" = full ]; then
    case " $SELECTED_FULL_GROUPS " in *" $1 "*) ;; *) return 1 ;; esac
  elif [ "$SELF_TEST_MODE" != full ] && { [ "$1" = export ] || [ "$1" = upgrade ]; }; then
    return 1
  fi
  GROUPS_RAN="$GROUPS_RAN $1 "
  measure_event "group:$1"
  if [ -z "$ONLY_GROUP" ] && [ "$SELF_TEST_MODE" = fast ]; then
    fast_check_group "$1"
    return 1
  fi
  GROUP_START_SECONDS=$(self_test_now)
  return 0
}

# SCENARIO HELPERS BEGIN
scenario_group_begin() { # <group>; isolate markers in whole-suite runs.
  SCENARIO_GROUP=$1
  case "$1" in
    controller) SCENARIO_BLOCKS=$CONTROLLER_BLOCKS; SCENARIO_TAGS=$CONTROLLER_SCENARIOS ;;
    stations) SCENARIO_BLOCKS=$STATIONS_BLOCKS; SCENARIO_TAGS=$STATIONS_SCENARIOS ;;
    upgrade) SCENARIO_BLOCKS=$UPGRADE_BLOCKS; SCENARIO_TAGS=$UPGRADE_SCENARIOS ;;
  esac
  SCENARIO_BLOCKS_RAN=" "
  SCENARIO_WALL_TAG=""
  : > "$TMP/scenario-wall"
}

scenario_selected() { # <tag>; no flag means every scenario, including CI's --full run.
  [ "$SCENARIO_SET" = 1 ] || return 0
  case ",$SCENARIOS," in *",$1,"*) return 0 ;; esac
  return 1
}

scenario_wall_end() {
  [ -n "$SCENARIO_WALL_TAG" ] || return 0
  printf '%s %s\n' "$SCENARIO_WALL_TAG" "$(( $(self_test_now) - SCENARIO_START_SECONDS ))" \
    >> "$TMP/scenario-wall"
  SCENARIO_WALL_TAG=""
}

should_run_scenario() { # <tag> <unique-block-name>
  scenario_wall_end
  case " $SCENARIO_BLOCKS " in
    *" $2:$1 "*) ;;
    *) case "$SCENARIO_GROUP" in
         controller) fail "unknown controller scenario block at call site: $2:$1" ;;
         stations) fail "unknown stations scenario block at call site: $2:$1" ;;
         upgrade) fail "unknown upgrade scenario block at call site: $2:$1" ;;
       esac ;;
  esac
  scenario_selected "$1" || return 1
  SCENARIO_BLOCKS_RAN="$SCENARIO_BLOCKS_RAN $2:$1 "
  measure_event "scenario:$1:$2"
  SCENARIO_WALL_TAG=$1
  SCENARIO_START_SECONDS=$(self_test_now)
  return 0
}

assert_scenarios_ran() {
  local block tag
  scenario_wall_end
  if [ "$SCENARIO_BLOCKS_RAN" = ' ' ]; then
    case "$SCENARIO_GROUP" in
      controller) fail 'no controller scenario block executed' ;;
      stations) fail 'no stations scenario block executed' ;;
      upgrade) fail 'no upgrade scenario block executed' ;;
    esac
  fi
  for block in $SCENARIO_BLOCKS; do
    tag=${block#*:}
    scenario_selected "$tag" || continue
    case "$SCENARIO_BLOCKS_RAN" in
      *" $block "*) ;;
      *) case "$SCENARIO_GROUP" in
           controller) fail "controller scenario block '$block' never executed" ;;
           stations) fail "stations scenario block '$block' never executed" ;;
           upgrade) fail "upgrade scenario block '$block' never executed" ;;
         esac ;;
    esac
  done
}
# SCENARIO HELPERS END

report_focused_wall_time() {
  local elapsed=$(( $(self_test_now) - GROUP_START_SECONDS )) status=0 tag tag_seconds
  local selected_tags=""
  if [ "$SCENARIO_SET" = 0 ]; then
    measure_event "group:$ONLY_GROUP:$elapsed"
    check_wall_ceiling "$ONLY_GROUP" "$elapsed" || status=1
  fi
  for tag in $SCENARIO_TAGS; do
    if scenario_selected "$tag"; then selected_tags="${selected_tags:+$selected_tags }$tag"; fi
  done
  for tag in $selected_tags; do
    if [ "$SCENARIO_SET" = 1 ] && [ "$selected_tags" = "$tag" ]; then
      # A single-tag shard carries the full cost of its shared group setup.
      tag_seconds=$elapsed
    else
      tag_seconds=$(awk -v tag="$tag" '$1 == tag { total+=$2 } END { print total+0 }' "$TMP/scenario-wall")
    fi
    measure_event "group:$ONLY_GROUP:$tag:$tag_seconds"
    if [ "$SCENARIO_SET" = 1 ] || [ "$ONLY_GROUP" = upgrade ]; then
      check_wall_ceiling "$ONLY_GROUP:$tag" "$tag_seconds" || status=1
    fi
  done
  return "$status"
}

workflow_contract_check() {
  local workflow_root=${1:-$ROOT}
  [ -f "$workflow_root/scripts/lib/workflow.sh" ] || fail 'workflow library is missing'
  # shellcheck disable=SC1091
  . "$workflow_root/scripts/lib/workflow.sh"
  workflow_load "$workflow_root" || fail 'workflow validation failed'
  # These legacy readers mention only part of the label set. Include label creation
  # when comparing the union, so the new escalation label is covered as well.
  local legacy_labels
  legacy_labels=$(grep -Eoh 'agent:[a-z]+|needs-[a-z-]+' \
    "$workflow_root/scripts/hooks/require-step-comment.sh" "$workflow_root/scripts/lifecycle-status.sh" \
    "$workflow_root/scripts/create-tags.sh" | LC_ALL=C sort -u)
  [ "$legacy_labels" = "$(workflow_labels)" ] || fail 'hard-coded workflow labels drifted from config/workflow.tsv'
}

fast_check_group() { # <group>; fast mode only
  case "$1" in
    contracts)
      workflow_contract_check
      [ -f "$ROOT/config/payload.tsv" ] || fail 'payload manifest is missing'
      [ -f "$ROOT/templates/harness/Makefile" ] || [ ! -f "$ROOT/scripts/export.sh" ] \
        || fail 'pristine Makefile is missing'
      if [ -f "$ROOT/scripts/export.sh" ]; then
        [ -f "$ROOT/scripts/tests/contracts.sh" ] || fail "missing self-test group file: contracts"
        # shellcheck source=/dev/null
        ( . "$ROOT/scripts/tests/contracts.sh" )
      fi
      ;;
    hooks)
      for hook in block-git-add-all block-push scan-secrets check-gate require-step-comment; do
        [ -x "$ROOT/scripts/hooks/$hook.sh" ] || fail "critical hook is missing: $hook"
      done
      must_block "$ROOT/scripts/hooks/block-git-add-all.sh" 'git add -A'
      must_allow "$ROOT/scripts/hooks/block-git-add-all.sh" 'git add scripts/self-test.sh'
      must_block "$ROOT/scripts/hooks/block-push.sh" 'git push origin main'
      must_allow "$ROOT/scripts/hooks/block-push.sh" 'git status --short'
      ;;
    plan-to-issues)
      [ -x "$ROOT/scripts/plan-to-issues.sh" ] || fail 'plan driver is missing'
      bash -n "$ROOT/scripts/plan-to-issues.sh" || fail 'plan driver has invalid syntax'
      ;;
    controller)
      ( . "$ROOT/scripts/lib/roles.sh"; roles_load "$ROOT" false ) || fail 'invalid station assignments'
      ;;
    stations)
      [ -f "$ROOT/scripts/lib/journal.sh" ] || fail "journal library is missing"
      ;;
    lifecycle)
      [ -x "$ROOT/scripts/lifecycle-status.sh" ] || fail 'lifecycle gate is missing'
      bash -n "$ROOT/scripts/lifecycle-status.sh" || fail 'lifecycle gate has invalid syntax'
      ;;
  esac
}

# A conservative, stateless predicate over the integration base and manifest destinations.
# Return true on a harness change OR any inability to compute the changed set.
harness_changed() {
  local ref resolved="" base path destination
  for ref in "${AGENTIC_BASE_REF:-}" "${GITHUB_BASE_REF:+origin/$GITHUB_BASE_REF}" \
             origin/HEAD origin/main origin/master; do
    [ -n "$ref" ] || continue
    if resolved=$(git -C "$ROOT" rev-parse --verify --end-of-options "$ref^{commit}" 2>/dev/null); then
      break
    fi
    resolved=""
  done
  [ -n "$resolved" ] || return 0
  base=$(git -C "$ROOT" merge-base HEAD "$resolved" 2>/dev/null) || return 0
  # --no-renames keeps the deleted harness path when a file moves outside the payload.
  git -C "$ROOT" diff --no-renames --name-only -z "$base" -- > "$TMP/harness-changes" 2>/dev/null \
    || return 0
  git -C "$ROOT" ls-files --others --exclude-standard -z >> "$TMP/harness-changes" 2>/dev/null \
    || return 0
  [ -r "$ROOT/config/payload.tsv" ] || return 0
  # Validate that destination enumeration succeeded rather than treating an empty or
  # broken manifest as proof that no path is owned. NUL paths preserve spaces/newlines.
  awk -F '\t' '
    /^#/ || /^$/ { next }
    NF != 5 { exit 1 }
    $5 == "export" { if ($2 == "") exit 1; found=1; print $2 }
    END { if (!found) exit 1 }
  ' "$ROOT/config/payload.tsv" > "$TMP/harness-destinations" || return 0
  while IFS= read -r -d '' path; do
    while IFS= read -r destination; do
      case "$path" in "$destination"|"$destination"/*) return 0 ;; esac
    done < "$TMP/harness-destinations"
  done < "$TMP/harness-changes"
  return 1
}

SELECTED_FULL_GROUPS=$SELF_TEST_GROUPS
if [ "$SELF_TEST_MODE" = full ] && [ -z "$ONLY_GROUP" ] && [ "$ALL_GROUPS" = 0 ] \
   && [ ! -f "$ROOT/scripts/export.sh" ] && ! harness_changed; then
  SELECTED_FULL_GROUPS=""
  for scope_entry in $SELF_TEST_GROUP_SCOPES; do
    case "$scope_entry" in
      *:local) SELECTED_FULL_GROUPS="${SELECTED_FULL_GROUPS}${SELECTED_FULL_GROUPS:+ }${scope_entry%:*}" ;;
    esac
  done
fi

if [ "$SHIP_GATE" = 1 ]; then
  [ -z "$ONLY_GROUP" ] && [ "$SCENARIO_SET" = 0 ] \
    || { echo 'error: --ship-gate cannot select groups or scenarios' >&2; exit 2; }
  [ -x "$ROOT/scripts/export.sh" ] || fail 'ship-gate requires the scaffold source checkout'
  fresh_export "$ROOT" "$TMP/ship-export" || fail 'ship-gate export failed'
  git -C "$TMP/ship-export" init -q --template= || fail 'ship-gate could not initialize the exported fixture'
  gate_events="$TMP/ship-gate.events"
  : > "$gate_events"
  if ! (cd "$TMP/ship-export" && AGENTIC_MEASURE_EVENTS="$gate_events" scripts/self-test.sh --full --all-groups); then
    gate_group=$(awk '
      /^group:[^:]+$/ { group=substr($0,7) }
      /^(shard|group)_failure:/ {
        sub(/^[^:]+:/, "")
        failed=failed (failed ? ", " : "") $0
      }
      END { print (failed ? failed : (group ? group : "startup")) }
    ' "$gate_events")
    fail "exported full suite failed (group: $gate_group)"
  fi
  check_fixture_budget exported "$(cost_count "$gate_events" fixture_file_copy)"
  echo 'ship-gate passed (exported full suite).'
  exit 0
fi

# Compare lengths before arithmetic so very large input safely hits the cap.
limit_jobs() { # <current limit> <positive decimal candidate>
  local limit="$1" candidate="$2"
  if [ "${#candidate}" -le "${#limit}" ] && [ "$candidate" -lt "$limit" ]; then
    printf '%s\n' "$candidate"
  else
    printf '%s\n' "$limit"
  fi
}

self_test_cpus() {
  local cpus
  cpus=$(nproc 2>/dev/null) || cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || cpus=1
  case "$cpus" in
    ''|0*|*[!0-9]*) cpus=1 ;;
  esac
  printf '%s\n' "$cpus"
}

# A shard that outlives three times its scaled wall ceiling is hung, not slow.
shard_hard_limit() { # <shard name>; prints seconds
  local key=${1/\//:} ceiling
  ceiling=${WALL_CEILINGS#*" $key="}
  ceiling=${ceiling%% *}
  printf '%s\n' $((ceiling * 3))
}

# Each shard runs in its own session, so one signal reaches its descendants.
kill_shard_group() { # <shard pid>
  local tick
  kill -TERM -- "-$1" 2>/dev/null || true
  for ((tick=0; tick<20; tick++)); do
    kill -0 -- "-$1" 2>/dev/null || return 0
    sleep 0.1
  done
  kill -KILL -- "-$1" 2>/dev/null || true
}

run_full_shards() {
  local group tag tags shard dir report seen jobs running=0 next=0 slot pid status elapsed limit
  local -a groups=() shards=() statuses=() deadlines=() limits=() killed=() args
  SHARD_PIDS=()
  read -r -a groups <<< "$SELECTED_FULL_GROUPS"
  for group in "${groups[@]}"; do
    case "$group" in
      controller) for tag in $CONTROLLER_SCENARIOS; do shards+=("$group/$tag"); done ;;
      stations) for tag in $STATIONS_SCENARIOS; do shards+=("$group/$tag"); done ;;
      *) shards+=("$group") ;;
    esac
  done
  jobs=$(limit_jobs "${#shards[@]}" "$(self_test_cpus)")
  if [ -n "$REQUESTED_JOBS" ]; then jobs=$(limit_jobs "$jobs" "$REQUESTED_JOBS"); fi
  if [ -f "$ROOT/scripts/export.sh" ]; then source_snapshot; fi

  # Bash 3.2 has no wait -n. Reap whichever worker finishes first so a slow
  # shard cannot keep an otherwise free slot idle. Print logs after collection.
  for shard in "${shards[@]}"; do
    while [ "$running" -ge "$jobs" ]; do
      for ((slot=0; slot<next; slot++)); do
        pid=${SHARD_PIDS[$slot]}
        [ "$pid" != 0 ] || continue
        if kill -0 "$pid" 2>/dev/null; then
          [ "$SECONDS" -ge "${deadlines[$slot]}" ] || continue
          kill_shard_group "$pid"
          killed[slot]=1
        fi
        status=0
        wait "$pid" || status=$?
        if [ -n "${killed[$slot]:-}" ]; then status=124; fi
        statuses[slot]=$status
        SHARD_PIDS[slot]=0
        running=$((running-1))
      done
      if [ "$running" -ge "$jobs" ]; then sleep 0.1; fi
    done
    dir="$TMP/$next"
    mkdir "$dir"
    # Keep the local budget stream separate from the optional report, which
    # also includes events emitted by nested self-test invocations.
    report=""
    if [ -n "$REPORT_EVENTS" ]; then report="$dir/report-events"; fi
    args=(--only "${shard%%/*}")
    case "$shard" in */*) args+=(--scenario "${shard#*/}") ;; esac
    limit=$(shard_hard_limit "$shard")
    limits[next]=$limit
    deadlines[next]=$((SECONDS + limit))
    AGENTIC_FLOW_BUDGET_POLICY="$BUDGET_OVERRIDES" AGENTIC_SELF_TEST_SHARD_DIR="$dir" AGENTIC_MEASURE_EVENTS="$report" \
      perl -MPOSIX=setsid -e 'setsid() or die $!; exec @ARGV' \
      bash "$ROOT/scripts/self-test.sh" "${args[@]}" > "$dir/log" 2>&1 &
    SHARD_PIDS[next]=$!
    running=$((running+1))
    next=$((next+1))
  done

  for ((slot=0; slot<next; slot++)); do
    shard=${shards[$slot]}
    group=${shard%%/*}
    dir="$TMP/$slot"
    pid=${SHARD_PIDS[$slot]}
    status=${statuses[$slot]:-0}
    if [ "$pid" != 0 ]; then
      while kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "${deadlines[$slot]}" ]; do sleep 0.1; done
      if kill -0 "$pid" 2>/dev/null; then
        kill_shard_group "$pid"
        killed[slot]=1
      fi
      wait "$pid" || status=$?
      SHARD_PIDS[slot]=0
      if [ -n "${killed[$slot]:-}" ]; then status=124; fi
    fi
    printf '%s\n' "--- self-test shard: $shard ---"
    cat "$dir/log"
    if [ -f "$dir/budget-overruns" ]; then cat "$dir/budget-overruns" >> "$BUDGET_ROWS"; fi
    seen=""
    if [ -f "$dir/local-events" ]; then
      cat "$dir/local-events" >> "$LOCAL_EVENTS"
      seen=$(sed -n 's/^group:\([^:]*\)$/\1/p' "$dir/local-events")
    fi
    if [ -n "$REPORT_EVENTS" ] && [ -f "$dir/report-events" ]; then
      cat "$dir/report-events" >> "$REPORT_EVENTS"
    fi
    if [ -n "${killed[$slot]:-}" ]; then
      echo "self-test failed: shard $shard exceeded its hard limit of ${limits[$slot]} seconds (3 x wall ceiling $((limits[slot] / 3)))" >&2
    elif [ "$status" != 0 ]; then
      echo "self-test failed: shard $shard exited $status" >&2
    fi
    if [ "$seen" = "$group" ]; then
      GROUPS_RAN="$GROUPS_RAN $group "
    else
      echo "self-test failed: shard '$shard' never executed group '$group' exactly once" >&2
    fi
    if [ "$status" = 0 ] && [ "$seen" = "$group" ]; then
      if grep -Eq "^group:${shard/\//:}:[0-9]+$" "$dir/local-events"; then continue; fi
      echo "self-test failed: shard '$shard' did not record its wall seconds" >&2
    fi
    measure_event "shard_failure:$shard"
    FULL_FAILED=1
  done

  # Untagged groups each have one shard and check their own ceiling. A tagged
  # group's total is the sum of its shards' own seconds, irrespective of overlap.
  for group in "${groups[@]}"; do
    case "$group" in
      stations) tags=$STATIONS_SCENARIOS ;;
      controller) tags=$CONTROLLER_SCENARIOS ;;
      *) continue ;;
    esac
    elapsed=$(awk -F : -v group="$group" -v tags="$tags" '
      BEGIN {
        expected=split(tags, order, " ")
        for (i=1; i<=expected; i++) pending[order[i]]=1
      }
      $1 == "group" && $2 == group && NF == 4 && ($3 in pending) {
        total+=$4; count++; delete pending[$3]
      }
      END { if (count == expected) print total+0 }
    ' "$LOCAL_EVENTS")
    [ -n "$elapsed" ] || continue # A failed shard may have no timing record.
    measure_event "group:$group:$elapsed"
    if ! check_wall_ceiling "$group" "$elapsed"; then
      measure_event "group_failure:$group"
      FULL_FAILED=1
    fi
  done
}

FULL_FAILED=0
if [ "$SELF_TEST_MODE" = full ] && [ -z "$ONLY_GROUP" ]; then
  run_full_shards
else
# Group files are linted separately by shell-inventory.sh. Following all of them
# here combines the suite into one memory-heavy ShellCheck analysis.
# --- export invariants (scaffold repo only, full suite only) -----------------------------
if should_run export; then
  [ -f "$ROOT/scripts/tests/export.sh" ] || fail "missing self-test group file: export"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/export.sh"
fi

if should_run contracts; then
  [ -f "$ROOT/scripts/tests/contracts.sh" ] || fail "missing self-test group file: contracts"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/contracts.sh"
fi

if should_run upgrade; then
  [ -f "$ROOT/scripts/tests/upgrade.sh" ] || fail "missing self-test group file: upgrade"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/upgrade.sh"
fi

if should_run hooks; then
  [ -f "$ROOT/scripts/tests/hooks.sh" ] || fail "missing self-test group file: hooks"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/hooks.sh"
fi

if should_run plan-to-issues; then
  [ -f "$ROOT/scripts/tests/plan-to-issues.sh" ] || fail "missing self-test group file: plan-to-issues"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/plan-to-issues.sh"
fi

if should_run lifecycle; then
  [ -f "$ROOT/scripts/tests/lifecycle.sh" ] || fail "missing self-test group file: lifecycle"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/lifecycle.sh"
fi

if should_run stations; then
  scenario_group_begin stations
  [ -f "$ROOT/scripts/tests/stations.sh" ] || fail "missing self-test group file: stations"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/stations.sh"
  assert_scenarios_ran
fi

if should_run controller; then
  scenario_group_begin controller
  [ -f "$ROOT/scripts/tests/controller.sh" ] || fail "missing self-test group file: controller"
  # shellcheck source=/dev/null
  . "$ROOT/scripts/tests/controller.sh"
  assert_scenarios_ran
fi
fi

# --- the run did what the mode promised --------------------------------------------------
# Without this, deleting or mis-guarding a group's `if should_run` block still prints
# "self-test passed." A pass has to mean the groups for this mode actually executed.
if [ -n "$ONLY_GROUP" ]; then
  EXPECTED_GROUPS="$ONLY_GROUP"
elif [ "$SELF_TEST_MODE" = full ]; then
  EXPECTED_GROUPS="$SELECTED_FULL_GROUPS"
else
  EXPECTED_GROUPS='contracts hooks plan-to-issues lifecycle stations controller'
fi
for group in $EXPECTED_GROUPS; do
  case "$GROUPS_RAN" in
    *" $group "*) ;;
    *) fail "self-test group '$group' never executed in $([ -n "$ONLY_GROUP" ] \
         && echo "--only $ONLY_GROUP" || echo "--$SELF_TEST_MODE") mode" ;;
  esac
done
for group in $GROUPS_RAN; do
  case " $EXPECTED_GROUPS " in
    *" $group "*) ;;
    *) fail "self-test ran unrelated group '$group'" ;;
  esac
done

# The F-11 table was approved before these limits were set. Keep the two copy
# counters together: fewer snapshots cannot conceal whole-tree derived fixtures.
if [ -z "$ONLY_GROUP" ]; then
  assert_cost_budget "$LOCAL_EVENTS" "$SELF_TEST_MODE"
else
  report_focused_wall_time
fi

[ "$FULL_FAILED" = 0 ] || exit 1
if [ -z "$SHARD_DIR" ]; then echo "self-test passed."; fi
