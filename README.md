# herdr-hunk

The interactive [hunk](https://hunk.dev) plugin for [herdr](https://herdr.dev): pick any diff with fzf, review it in a pane or tab, and let it auto-open a live diff whenever a coding agent finishes with uncommitted changes.

Requires herdr ≥ 0.7.0, [hunk](https://hunk.dev) (`brew install hunk`), fzf 0.45 or later, and `jq`.

## The picker

One shortcut opens a persistent horizontal picker. Its first line is the fixed menu:

`Pick commit | Worktree | Staged | Upstream | Stash`

`Pick commit` is the default: it covers the last or focused commit, a marked commit, and an inclusive two-commit range. Commit and stash lists are searchable inline; the `hunk>` prompt and list appear only in those modes.

![persistent horizontal hunk picker in a split pane](docs/picker-split.jpeg)

| Mode | Review |
|---|---|
| Pick commit | Inline commit search → `hunk show <sha>`; two marks open an inclusive range |
| Worktree | `hunk diff --watch`: auto-refreshes as files change |
| Staged | `hunk diff --staged` |
| Upstream | `hunk diff <upstream>..<branch>` (uses `@{upstream}`, then falls back to `origin/main`, `origin/master`, `main`, `master`) |
| Stash | Search stashes inline and review the focused entry with `hunk stash show <ref>` |

### Picker keys

- `Up`/`Down` move through visible commit or stash rows.
- With an empty query, `Left`/`Right` switch modes in the order above and wrap around. With a non-empty query, they move the query cursor instead.
- `Tab` and `Shift-Tab` toggle and advance commit marks in `Pick commit` only, with at most two marks.
- `Enter` with no marks opens the focused commit; with one mark it opens the marked commit; with two marks it opens an inclusive range. History order determines the older and newer endpoints, and a root commit uses Git's empty-tree endpoint so it remains included. In the other modes, `Enter` opens the active target or focused stash.
- `Escape` clears a non-empty query. With an empty query, it exits the picker.
- Every review starts a new Hunk child, including when Hunk is already open. Press `q` in Hunk to return to the picker with its mode, query, focused row, and commit marks or stash row unchanged.

Pick commit keeps the stat preview inline while you search and mark up to two rows:

![two marked commits in the Pick commit list](docs/range-picker.png)

Enter opens the review in the picker pane:

![Hunk review opened from the picker](docs/diff-split.png)

Also available full-size in its own tab:

![persistent horizontal hunk picker in its own tab](docs/picker-tab.jpeg)

## Autodiff — auto-open when an agent finishes

When a coding agent's pane goes idle with uncommitted changes, a live hunk diff opens in a split beside it, unfocused. Works with any agent herdr tracks (claude, codex, pi, opencode, cursor, copilot, and more — `herdr integration install <agent>`).

It stays out of the way:

- skips panes that aren't in a git repo, or repos with nothing uncommitted
- skips when a hunk viewer is already open for that repo (its `--watch` keeps it fresh)
- once you close the pane, it won't reopen until the agent produces *new* changes

**Autodiff is ON by default** once the plugin is installed. Toggle it with the `toggle-autodiff` action — a toast confirms the state:

![autodiff toggle toast](docs/autodiff-toast.jpeg)

Check or set it manually:

```bash
ls "$(herdr plugin config-dir herdr-hunk)"                        # empty = ON
touch "$(herdr plugin config-dir herdr-hunk)/autodiff-off"        # force OFF
rm "$(herdr plugin config-dir herdr-hunk)/autodiff-off"           # force ON
```

Note: quick double-presses of the toggle work, but herdr queues toasts — the second toast appears after the first expires.

## Install

```bash
herdr plugin install JacquesvanWyk/herdr-hunk
herdr plugin list   # confirm herdr-hunk is registered
```

For local development:

```bash
herdr plugin link /path/to/herdr-hunk
```

## Keybindings

Add to `~/.config/herdr/config.toml`:

```toml
[[keys.command]]              # persistent picker in a split
key = "ctrl+alt+d"
type = "shell"
command = "herdr plugin action invoke open-hunk-picker --plugin herdr-hunk"

[[keys.command]]              # persistent picker in its own tab
key = "ctrl+alt+shift+d"
type = "shell"
command = "herdr plugin action invoke open-hunk-picker-tab --plugin herdr-hunk"

[[keys.command]]              # autodiff on/off
key = "ctrl+alt+a"
type = "shell"
command = "herdr plugin action invoke toggle-autodiff --plugin herdr-hunk"
```

> **Pick keys that fit your setup.** These are suggestions. herdr reserves most
> `prefix+<letter>` chords for its built-ins (pane navigation on `prefix+h/j/k/l`, tab
> nav, workspace actions — see the herdr keybindings reference), so this plugin uses
> `ctrl+alt+*` direct chords to stay clear of them and of your other plugins. Rebind to
> whatever is free on your system. If `ctrl+alt+shift+*` doesn't register in your terminal,
> use a plain `ctrl+alt+<letter>` for the tab action instead.

Then reload:

```bash
herdr server reload-config
```

## Actions

| Action | Description |
|---|---|
| `open-hunk-picker` | persistent horizontal fzf picker in a split pane |
| `open-hunk-picker-tab` | persistent horizontal fzf picker in its own tab |
| `open-hunk-watch` | toggle a live working-tree diff split (open / focus / close) |
| `toggle-autodiff` | turn the agent-idle auto-open on or off |

Invoke any directly:

```bash
herdr plugin action invoke open-hunk-picker --plugin herdr-hunk
```

## Theme

Set `HUNK_THEME` to pass a theme to hunk (e.g. `rose-pine`, `catppuccin-mocha`, `tokyo-night`), or configure hunk itself in `~/.config/hunk/config.toml`.
