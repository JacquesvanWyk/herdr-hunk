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
      [ -n "$selection" ] && git show --stat --color=always "$selection"
      ;;
    stash)
      selection="$(selection_ref "$selection")"
      [ -n "$selection" ] && git stash show --stat --color=always "$selection"
      ;;
    worktree|staged|upstream)
      ;;
  esac
}

internal_transition() {
  local state_dir="$1"
  local requested_mode="${2:-}"
  local current_mode
  current_mode="$(mode_for_state "$state_dir")" || return 1

  case "$requested_mode" in
    commit|worktree|staged|upstream|stash)
      ;;
    next)
      case "$current_mode" in
        commit) requested_mode=worktree ;;
        worktree) requested_mode=staged ;;
        staged) requested_mode=upstream ;;
        upstream) requested_mode=stash ;;
        stash) requested_mode=commit ;;
        *) requested_mode=commit ;;
      esac
      ;;
    previous)
      case "$current_mode" in
        commit) requested_mode=stash ;;
        worktree) requested_mode=commit ;;
        staged) requested_mode=worktree ;;
        upstream) requested_mode=staged ;;
        stash) requested_mode=upstream ;;
        *) requested_mode=commit ;;
      esac
      ;;
    *)
      return 1
      ;;
  esac

  printf '%s\n' "$requested_mode" > "$state_dir/mode"
}

internal_open() {
  local state_dir="$1"
  local selection="${2:-}"
  local mode
  mode="$(mode_for_state "$state_dir")" || return 0

  case "$mode" in
    commit)
      selection="$(selection_ref "$selection")"
      [ -n "$selection" ] && hunk show "$selection" ${theme_args[@]+"${theme_args[@]}"}
      ;;
    worktree)
      hunk diff --watch ${theme_args[@]+"${theme_args[@]}"}
      ;;
    staged)
      hunk diff --staged ${theme_args[@]+"${theme_args[@]}"}
      ;;
    upstream)
      local branch upstream candidate
      branch="$(git branch --show-current)"
      [ -n "$branch" ] || branch=HEAD
      upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)" || upstream=""
      if [ -z "$upstream" ]; then
        for candidate in origin/main origin/master main master; do
          if git rev-parse --verify -q "$candidate" >/dev/null 2>&1; then
            upstream="$candidate"
            break
          fi
        done
      fi
      if [ -z "$upstream" ]; then
        printf 'no upstream or base branch found\n'
        read -r -n1 -s -p 'press any key to close'
        return 1
      fi
      hunk diff "$upstream..$branch" ${theme_args[@]+"${theme_args[@]}"}
      ;;
    stash)
      selection="$(selection_ref "$selection")"
      [ -n "$selection" ] && hunk stash show "$selection" ${theme_args[@]+"${theme_args[@]}"}
      ;;
  esac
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
      internal_transition "$internal_state_dir" "${4:-}"
      ;;
    open)
      internal_open "$internal_state_dir" "${4:-}"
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
  printf '%s\n' commit > "$state_dir/mode"
  local initial_header initial_prompt
  initial_header="$(picker_header commit)"
  initial_prompt="$(picker_prompt commit)"

  printf -v candidate_command 'bash %q --internal candidates %q' \
    "$script_path" "$state_dir"
  printf -v preview_command 'bash %q --internal preview %q {}' \
    "$script_path" "$state_dir"
  printf -v open_command 'bash %q --internal open %q {}' \
    "$script_path" "$state_dir"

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
    --bind "start:reload($candidate_command)" \
    --bind "enter:execute($open_command)"

}

controller
