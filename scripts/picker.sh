#!/usr/bin/env bash
# Runs INSIDE the herdr pane (has a TTY, cwd = the invoking pane's project).
# Keep the fzf process alive while Hunk child processes run so the picker can
# be resumed after each review.
set -uo pipefail

script_path="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/$(basename "${BASH_SOURCE[0]:-$0}")"

theme_args=()
[ -n "${HUNK_THEME:-}" ] && theme_args=(--theme "$HUNK_THEME")

if ! command -v hunk >/dev/null 2>&1; then
  printf 'hunk not found on PATH (brew install hunk)\n'
  read -r -n1 -s -p 'press any key to close'
  exit 1
fi

if ! repo_root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  printf 'not a git repository: %s\n' "$PWD"
  read -r -n1 -s -p 'press any key to close'
  exit 1
fi

mode_for_state() {
  cat "$1/mode" 2>/dev/null
}

selection_ref() {
  local selection="$1"
  printf '%s\n' "${selection%%$'\t'*}"
}
picker_mode_label() {
  case "${1:-commit}" in
    commit) printf '%s' 'Pick commit' ;;
    worktree) printf '%s' 'Worktree' ;;
    staged) printf '%s' 'Staged' ;;
    upstream) printf '%s' 'Upstream' ;;
    stash) printf '%s' 'Stash' ;;
    *) printf '%s' 'Pick commit' ;;
  esac
}

picker_mode_hint() {
  case "${1:-commit}" in
    commit) printf '%s' 'Tab mark | Enter open | Left/Right switch | Esc clear/quit' ;;
    stash) printf '%s' 'Enter open | Left/Right switch | Esc clear/quit' ;;
    worktree|staged|upstream) printf '%s' 'Enter open | Left/Right switch | Esc quit' ;;
    *) printf '%s' 'Tab mark | Enter open | Left/Right switch | Esc clear/quit' ;;
  esac
}

picker_header_label() {
  local label="$1"
  local active_label="$2"

  if [ "$label" = "$active_label" ]; then
    printf '\033[1;7m%s\033[0m' "$label"
  else
    printf '%s' "$label"
  fi
}

picker_header() {
  local mode="${1:-commit}"
  local active_label
  active_label="$(picker_mode_label "$mode")"

  printf '%s | %s | %s | %s | %s\n' \
    "$(picker_header_label 'Pick commit' "$active_label")" \
    "$(picker_header_label 'Worktree' "$active_label")" \
    "$(picker_header_label 'Staged' "$active_label")" \
    "$(picker_header_label 'Upstream' "$active_label")" \
    "$(picker_header_label 'Stash' "$active_label")"
  picker_mode_hint "$mode"
}

picker_prompt() {
  case "${1:-commit}" in
    commit|stash) printf '%s' 'hunk> ' ;;
    *) printf '%s' '' ;;
  esac
}

toggle_selection_state() {
  local state_dir="$1"
  local record="${2:-}"
  local ref selected
  local selected_file="$state_dir/selected"
  local selected_tmp="$selected_file.tmp"
  local found=0
  local count=0

  ref="$(selection_ref "$record")"
  [ -n "$ref" ] || return 0
  [ -f "$selected_file" ] || : > "$selected_file"
  : > "$selected_tmp" || return 1

  while IFS= read -r selected; do
    [ -n "$selected" ] || continue
    if [ "$selected" = "$ref" ]; then
      found=1
      continue
    fi
    printf '%s\n' "$selected" >> "$selected_tmp" || return 1
    count=$(( count + 1 ))
  done < "$selected_file"

  if [ "$found" -eq 0 ] && [ "$count" -lt 2 ]; then
    printf '%s\n' "$ref" >> "$selected_tmp" || return 1
  fi
  mv "$selected_tmp" "$selected_file"
}



internal_candidates() {
  local state_dir="$1"
  local mode
  mode="$(mode_for_state "$state_dir")" || return 0

  case "$mode" in
    commit)
      git log --format='%H%x09%C(yellow)%h%C(reset) %s' --color=always -200
      ;;
    stash)
      git stash list --format='%gd%x09%gd: %gs'
      ;;
    worktree|staged|upstream)
      ;;
  esac
}

internal_preview() {
  local state_dir="$1"
  local selection="${2:-}"
  local mode
  mode="$(mode_for_state "$state_dir")" || return 0

  case "$mode" in
    commit)
      selection="$(selection_ref "$selection")"
      case "$selection" in
        stash@\{*\}) return 0 ;;
      esac
      [ -n "$selection" ] && git show --stat --color=always "$selection"
      ;;
    stash)
      selection="$(selection_ref "$selection")"
      case "$selection" in
        stash@\{*\}) git stash show --stat --color=always "$selection" ;;
      esac
      ;;
    worktree|staged|upstream)
      ;;
  esac
}


internal_transition() {
  local state_dir="$1"
  local requested_mode="${2:-}"
  local value="${3:-}"
  local current_mode
  current_mode="$(mode_for_state "$state_dir")" || return 1

  case "$requested_mode" in
    header)
      picker_header "$current_mode"
      return 0
      ;;
    escape)
      if [ -n "$value" ]; then
        printf '%s' 'clear-query'
      elif [ -s "$state_dir/selected" ]; then
        : > "$state_dir/selected"
        printf '%s' 'clear-selection'
      else
        printf '%s' 'abort'
      fi
      return 0
      ;;
    mark-down)
      if [ "$current_mode" = commit ]; then
        toggle_selection_state "$state_dir" "$value" || return 1
        printf '%s' 'toggle+down'
      else
        printf '%s' 'ignore'
      fi
      return 0
      ;;
    mark-up)
      if [ "$current_mode" = commit ]; then
        toggle_selection_state "$state_dir" "$value" || return 1
        printf '%s' 'toggle+up'
      else
        printf '%s' 'ignore'
      fi
      return 0
      ;;
    next|previous)
      if [ -n "$value" ]; then
        [ "$requested_mode" = next ] && printf '%s' 'forward-char' || printf '%s' 'backward-char'
        return 0
      fi
      case "$requested_mode:$current_mode" in
        next:commit) requested_mode=worktree ;;
        next:worktree) requested_mode=staged ;;
        next:staged) requested_mode=upstream ;;
        next:upstream) requested_mode=stash ;;
        next:stash) requested_mode=commit ;;
        previous:commit) requested_mode=stash ;;
        previous:worktree) requested_mode=commit ;;
        previous:staged) requested_mode=worktree ;;
        previous:upstream) requested_mode=staged ;;
        previous:stash) requested_mode=upstream ;;
        *) return 1 ;;
      esac
      ;;
    commit|worktree|staged|upstream|stash)
      ;;
    *)
      return 1
      ;;
  esac

  local mode_tmp="$state_dir/mode.tmp"
  printf '%s\n' "$requested_mode" > "$mode_tmp" || return 1
  mv "$mode_tmp" "$state_dir/mode" || return 1
  : > "$state_dir/selected"

  printf '%s' 'hide-preview+reload-sync(bash "$HUNK_PICKER_SCRIPT_PATH" --internal candidates "$HUNK_PICKER_STATE_DIR")+'
  case "$requested_mode" in
    commit|stash)
      printf '%s' 'enable-search+unbind(change)+show-preview+change-prompt('
      ;;
    worktree|staged|upstream)
      printf '%s' 'disable-search+rebind(change)+change-prompt('
      ;;
  esac
  picker_prompt "$requested_mode"
  printf '%s' ')+clear-selection+first'
}

commit_history_order() {
  local first="$1"
  local second="$2"
  local candidate

  while IFS= read -r candidate; do
    case "$candidate" in
      "$first")
        printf '%s\n%s\n' "$first" "$second"
        return 0
        ;;
      "$second")
        printf '%s\n%s\n' "$second" "$first"
        return 0
        ;;
    esac
  done < <(git log --format='%H' -200 2>/dev/null)

  return 1
}

commit_range() {
  local first="$1"
  local second="$2"
  local ordered newer older older_parent commit_line

  ordered="$(commit_history_order "$first" "$second")" || return 1
  newer="${ordered%%$'\n'*}"
  older="${ordered#*$'\n'}"
  [ -n "$newer" ] && [ -n "$older" ] || return 1

  git rev-parse --verify "${older}^{commit}" >/dev/null 2>&1 || return 1
  older_parent=""
  while IFS= read -r commit_line; do
    case "$commit_line" in
      parent\ *)
        older_parent="${commit_line#parent }"
        break
        ;;
    esac
  done < <(git cat-file -p "$older" 2>/dev/null)
  if [ -n "$older_parent" ]; then
    git rev-parse --verify "${older_parent}^{commit}" >/dev/null 2>&1 || return 1
  else
    older_parent="$(git hash-object -t tree --stdin </dev/null)" || return 1
  fi

  printf '%s..%s' "$older_parent" "$newer"
}

review_commit() {
  local query="${1:-}"
  local current_record="${2:-}"
  local selected_count="${3:-0}"
  local current_sha marked_sha first_mark second_mark range
  local -a marked_records=("${@:4}")

  if [ -n "$query" ]; then
    [ -n "$current_record" ] || return 0
  fi

  current_sha="$(selection_ref "$current_record")"
  [ -n "$current_sha" ] || return 0

  case "$selected_count" in
    0)
      hunk show "$current_sha" ${theme_args[@]+"${theme_args[@]}"}
      ;;
    1)
      [ -n "${marked_records[0]:-}" ] || return 0
      marked_sha="$(selection_ref "${marked_records[0]}")"
      [ -n "$marked_sha" ] || return 0
      hunk show "$marked_sha" ${theme_args[@]+"${theme_args[@]}"}
      ;;
    2)
      [ -n "${marked_records[0]:-}" ] || return 0
      [ -n "${marked_records[1]:-}" ] || return 0
      first_mark="$(selection_ref "${marked_records[0]}")"
      second_mark="$(selection_ref "${marked_records[1]}")"
      [ -n "$first_mark" ] && [ -n "$second_mark" ] || return 0
      range="$(commit_range "$first_mark" "$second_mark")" || {
        printf 'unable to resolve commit range\n' >&2
        return 1
      }
      hunk diff "$range" ${theme_args[@]+"${theme_args[@]}"}
      ;;
  esac
}

resolve_upstream() {
  local upstream candidate

  upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)" || upstream=""
  if [ -n "$upstream" ]; then
    printf '%s' "$upstream"
    return 0
  fi

  for candidate in origin/main origin/master main master; do
    if git rev-parse --verify -q "$candidate" >/dev/null 2>&1; then
      printf '%s' "$candidate"
      return 0
    fi
  done

  return 1
}

review() {
  local mode="$1"
  local selection="${2:-}"
  local query="${3:-}"
  local selected_count="${4:-0}"
  local branch upstream
  local -a hunk_command

  case "$mode" in
    commit)
      review_commit "$query" "$selection" "$selected_count" "${@:5}"
      return $?
      ;;
    worktree)
      hunk_command=(diff --watch)
      ;;
    staged)
      hunk_command=(diff --staged)
      ;;
    upstream)
      branch="$(git branch --show-current)"
      [ -n "$branch" ] || branch=HEAD
      if ! upstream="$(resolve_upstream)"; then
        printf 'no upstream or base branch found\n' >&2
        return 1
      fi
      hunk_command=(diff "$upstream..$branch")
      ;;
    stash)
      selection="$(selection_ref "$selection")"
      [ -n "$selection" ] || return 0
      hunk_command=(stash show "$selection")
      ;;
    *)
      return 0
      ;;
  esac

  hunk "${hunk_command[@]}" ${theme_args[@]+"${theme_args[@]}"}
}

review_error_pause() {
  printf '\n' >&2
  read -r -n1 -s -p 'press any key to return to picker' >&2
}

internal_open() {
  local state_dir="$1"
  local query="${2:-}"
  local current_record="${3:-}"
  shift 3
  local selected_count="$#"
  local mode

  if [ -n "$query" ]; then
    [ -n "$current_record" ] || return 0
  fi


  mode="$(mode_for_state "$state_dir")" || return 0
  if review "$mode" "$current_record" "$query" "$selected_count" "$@"; then
    return 0
  fi
  review_error_pause
  return 1
}

if [ "${1:-}" = "--internal" ]; then
  internal_command="${2:-}"
  internal_state_dir="${3:-}"
  [ -n "$internal_state_dir" ] || exit 2

  case "$internal_command" in
    candidates)
      internal_candidates "$internal_state_dir"
      ;;
    preview)
      internal_preview "$internal_state_dir" "${4:-}"
      ;;
    transition)
      internal_transition "$internal_state_dir" "${4:-}" "${5:-}" "${@:6}"
      ;;
    open)
      internal_open "$internal_state_dir" "${4:-}" "${5:-}" "${@:6}"
      ;;
    *)
      exit 2
      ;;
  esac
  exit $?
fi

controller() {
  state_dir="$(mktemp -d "${TMPDIR:-/tmp}/hunk-picker.XXXXXX")" || {
    printf 'unable to create picker state directory\n'
    read -r -n1 -s -p 'press any key to close'
    exit 1
  }
  trap 'rm -rf "$state_dir"' EXIT
  : > "$state_dir/selected"
  printf '%s\n' commit > "$state_dir/mode"
  export HUNK_PICKER_SCRIPT_PATH="$script_path"
  export HUNK_PICKER_STATE_DIR="$state_dir"

  local initial_header initial_prompt
  local candidate_command preview_command open_command
  local previous_command next_command escape_command
  local mark_down_command mark_up_command
  initial_header="$(picker_header commit)"
  initial_prompt="$(picker_prompt commit)"

  candidate_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal candidates "$HUNK_PICKER_STATE_DIR"'
  preview_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal preview "$HUNK_PICKER_STATE_DIR" {}'
  open_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal open "$HUNK_PICKER_STATE_DIR" {q} {} {+}'
  previous_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" previous {q}'
  next_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" next {q}'
  header_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" header'
  escape_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" escape {q}'
  mark_down_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" mark-down {}'
  mark_up_command='bash "$HUNK_PICKER_SCRIPT_PATH" --internal transition "$HUNK_PICKER_STATE_DIR" mark-up {}'

  fzf \
    --ansi \
    --no-sort \
    --delimiter=$'\t' \
    --with-nth=2.. \
    --multi=2 \
    --layout=reverse \
    --height=100% \
    --header-first \
    --header="$initial_header" \
    --prompt="$initial_prompt" \
    --preview "$preview_command" \
    --preview-window=right,55% \
    --bind "change:clear-query" \
    --bind "start:reload-sync($candidate_command)+unbind(change)" \
    --bind "left:transform($previous_command)+transform-header($header_command)" \
    --bind "right:transform($next_command)+transform-header($header_command)" \
    --bind "btab:transform($mark_up_command)" \
    --bind "tab:transform($mark_down_command)" \
    --bind "esc:transform($escape_command)" \
    --bind "enter:execute($open_command)"
}

controller
