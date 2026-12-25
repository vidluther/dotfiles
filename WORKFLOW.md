# Daily workflow

[Overview](README.md) · [Keyboard shortcuts](KEYBOARD_SHORTCUTS.md) · [Setup](SETUP.md)

## Work in Rex

Open a tab for the project and run the coding agent, shell, and development server in separate panes. Panes in the same checkout share file changes.

To review changes, focus a pane in the repository and search the Rex command palette for `GitButler`:

- **Workspace Status & Diff…** opens a picker. Choose all uncommitted changes, a file, a branch, or a commit to see the diff. Press `q` to close it.
- **Open TUI** opens GitButler in a split or focuses an existing GitButler pane. Choose **Open TUI (Popover)** for a temporary view over the window.
- **Open Desktop GUI** opens the repository in the GitButler desktop app.

For a view that stays open beside your panes, use the side panel. It follows the focused terminal's folder and refreshes as files change:

| Shortcut | Panel |
| --- | --- |
| `Option+Command+E` | **Files**: folder tree with Git marks. Markdown opens in Glow, other files in the Rex viewer. |
| `Option+Command+G` | **Changes**: uncommitted files with their diffs. `Enter` opens the file. `C` commits everything, or opens GitButler in a GitButler workspace. |

Press the same shortcut again to close the panel, or `Tab` inside it to switch between the two.

For an HTML file in **Files**, right-click it or press `o` to choose the terminal browser, the default browser, or its source. `Option`-click opens it straight in the terminal browser, in a pane that later files reuse as tabs.

If those commands are missing, [load the plugin in Rex](SETUP.md#8-set-up-rex-and-glow). To go straight to the working changes from a shell, run `but diff`.

## Read Markdown

Use Glow for a quick look at a file in the current terminal:

```fish
glow README.md
glow -p SETUP.md
```

`-p` opens a pager so you can scroll through a long file.

## Ghostty appearance and configuration

[`.config/ghostty/config`](.config/ghostty/config) sets Menlo, GitHub Dark Colorblind, spacing, and a cursor-warp animation. Ghostty also reads `~/Library/Application Support/com.mitchellh.ghostty/config` after the linked file. If **Cmd+,** opens that copy, check both for conflicting settings.

```fish
ghostty +list-fonts
ghostty +show-config
ghostty +validate-config
```

Use the font family name from `+list-fonts`. Reload with **Cmd+Shift+,** and open a new tab to see padding changes.
