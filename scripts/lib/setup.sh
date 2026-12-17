#!/usr/bin/env bash
# Terminal prompts over the project-local role, config and station commands.
SETUP_LIB=$(cd "${BASH_SOURCE[0]%/*}" && pwd -P)
# shellcheck source=scripts/lib/roles.sh
. "$SETUP_LIB/roles.sh"
# shellcheck source=scripts/lib/config.sh
. "$SETUP_LIB/config.sh"

setup_usage() {
  cat >&2 <<'EOF'
usage: scripts/agentic-flow setup [--help]
Run in a terminal from the Git project that owns the CLI. For a scripted setup, use:
  scripts/agentic-flow roles set <station> <cli> --scope project|operator
  scripts/agentic-flow config set <key> <value>
  scripts/agentic-flow doctor --stations
EOF
}

setup_choose_scope() {
  local answer attempt choices='[p]roject'
  if [ -n "$operator_path" ]; then choices="$choices / [o]perator"; fi
  for ((attempt=0; attempt<5; attempt++)); do
    printf 'Station assignment scope (%s) [project]: ' "$choices" >&2
    IFS= read -r answer || return 1
    case "$answer" in
      ''|p|project) scope=project; return 0 ;;
      o|operator) if [ -n "$operator_path" ]; then scope=operator; return 0; fi ;;
    esac
    printf 'Choose %s.\n' "$choices" >&2
  done
  return 1
}

setup_run() {
  local command
  scripts/agentic-flow "$@" || return $?
  printf -v command ' %q' "$@"
  replay+=("scripts/agentic-flow$command")
}

setup_choose_stations() {
  local station cli choices='manual' scoped="$ROLES_JSON" current answer chosen attempt
  for cli in claude codex opencode; do
    if command -v "$cli" >/dev/null 2>&1 && [ -f "$(roles_default_profile "$cli")" ]; then
      choices="$choices|$cli"
    fi
  done
  if [ "$scope" = project ]; then
    roles_load "$root" false || return 2
    local project_roles="$ROLES_JSON"
    ROLES_JSON=$scoped
    scoped=$project_roles
  fi

  for station in executor reviewer; do
    current=$(jq -er --arg station "$station" --arg scope "$scope" --argjson scoped "$scoped" '
      ($scoped[] | select(.station == $station and .layer == $scope) | .cli) //
      (.[] | select(.station == $station) | .cli)' <<< "$ROLES_JSON") || return 2
    for ((attempt=0; attempt<5; attempt++)); do
      printf '%s CLI (%s) [%s]: ' "$station" "$choices" "$current" >&2
      IFS= read -r answer || return 1
      chosen=${answer:-$current}
      case "$chosen" in
        "$current") break ;;
        manual|claude|codex|opencode)
          if [[ "|$choices|" == *"|$chosen|"* ]] &&
            setup_run roles set "$station" "$chosen" --scope "$scope"; then
            break
          fi ;;
      esac
      printf 'Choose %s or press Enter to keep %s.\n' "$choices" "$current" >&2
    done
    [ "$attempt" -lt 5 ] || return 1
    selections+=("$chosen")
  done
}

setup_effective_stations() {
  local station cli index=0
  roles_load "$root" || return 2
  for station in executor reviewer; do
    cli=$(jq -er --arg station "$station" '.[] | select(.station == $station) | .cli' <<< "$ROLES_JSON") ||
      return 2
    if [ "$cli" != "${selections[$index]}" ]; then
      printf 'operator override: %s uses %s; remove it with scripts/agentic-flow roles unset %s --scope operator\n' \
        "$station" "$cli" "$station"
    fi
    effective+=("$cli")
    index=$((index+1))
  done
}

setup_choose_config() { # tier and key glob
  local key tier type _default summary current answer attempt
  # config_load has validated the registry and resolved the effective values.
  while IFS=$'\t' read -r key tier type _default summary <&3 || [ -n "$key" ]; do
    # shellcheck disable=SC2053 # The caller supplies a key glob.
    [[ "$tier" = "$1" && "$key" = $2 ]] || continue
    current=$(config_get "$key") || return 2
    case "$type" in int:*|decimal:*) type=${type#*:} ;; esac
    for ((attempt=0; attempt<5; attempt++)); do
      printf '%s — %s (%s) [%s]: ' "$key" "$summary" "$type" "$current" >&2
      IFS= read -r answer || return 1
      if [ -z "$answer" ] || [ "$answer" = "$current" ]; then break; fi
      if setup_run config set "$key" "$answer"; then break; fi
    done
    [ "$attempt" -lt 5 ] || return 1
  done 3< config/config-keys.tsv
}

setup_choose_shipping_permissions() {
  printf '\nShipping permissions\n' >&2
  printf 'Approver shipping uses the values on the default branch.\n' >&2
  setup_choose_config project 'ship.*'
}

setup_probe_stations() {
  local answer attempt
  for ((attempt=0; attempt<5; attempt++)); do
    printf 'Effective stations: executor %s, reviewer %s\n' "${effective[0]}" "${effective[1]}"
    printf 'Run the station probes now? They launch each assigned CLI once. [Y/n] ' >&2
    IFS= read -r answer || return 0
    case "$answer" in
      ''|y|Y|yes|YES)
        replay+=('scripts/agentic-flow doctor --stations')
        scripts/agentic-flow doctor --stations || return 1
        return 0 ;;
      n|N|no|NO) return 0 ;;
    esac
    printf 'Enter yes or no.\n' >&2
  done
}

setup_cmd() ( # resolved CLI path
  local entry=$1 entry_dir root git_root operator_path scope status=0 command
  local -a replay selections effective
  shift
  if [ "$#" -ne 0 ]; then
    setup_usage
    [ "$#" -eq 1 ] && [ "$1" = --help ] && return 0
    return 2
  fi
  case $entry in */*) entry_dir=${entry%/*} ;; *) entry_dir=. ;; esac
  root=$(cd "$entry_dir/.." && pwd -P) || return 2
  git_root=$(git rev-parse --show-toplevel 2>/dev/null) &&
    git_root=$(cd "$git_root" && pwd -P) || git_root=
  if [ "$root" != "$git_root" ]; then
    printf 'setup: run inside the Git top-level project that owns this CLI (%s).\n' "$root" >&2
    return 2
  fi
  if [ ! -t 0 ]; then setup_usage; return 2; fi
  cd "$root" || return 2
  operator_path=$(roles_operator_path "$root" optional) || {
    [ "$?" -eq 1 ] || return 2
  }
  roles_load "$root" && config_load "$root" || return 2
  if setup_choose_scope && setup_choose_stations && setup_effective_stations &&
    setup_choose_config plan '*' && setup_choose_shipping_permissions; then
    setup_probe_stations || status=1
  elif [ "$?" -eq 2 ]; then
    status=2
  fi
  printf '\nEquivalent commands (run from %s):\n' "$root"
  for command in ${replay[@]+"${replay[@]}"}; do printf '%s\n' "$command"; done
  return "$status"
)
