# Daily workflow

[Overview](README.md) · [Keyboard shortcuts](KEYBOARD_SHORTCUTS.md) · [Setup](SETUP.md)

## Work in Rex

Open a tab for the project and run the coding agent, shell, and development server in separate panes. Panes in the same checkout share file changes.

To review changes, focus a pane in the repository and search the Rex command palette for `GitButler`:

- **Workspace Status & Diff…** opens a picker. Choose all uncommitted changes, a file, a branch, or a commit to see the diff in Leaf.
- **Open TUI** opens GitButler in a split or focuses an existing GitButler pane. Choose **Open TUI (Popover)** for a temporary view over the window.
- **Open Desktop GUI** opens the repository in the GitButler desktop app.

If those commands are missing, [load the plugin in Rex](SETUP.md#8-set-up-rex-glow-and-leaf). To go straight to the working changes from a shell, run `leaf diff`.

## Read Markdown

Use Glow for a quick look at a file in the current terminal:

```fish
glow README.md
glow -p SETUP.md
```

`-p` opens a pager so you can scroll through a long file. For an outline, search, and bookmarks, open the file in Leaf instead:

```fish
leaf SETUP.md
```

Press **t** for the outline or **f** to search. [Leaf settings](.config/leaf/config.toml) also control how diffs wrap and refresh.

## Ghostty appearance and configuration

[`.config/ghostty/config`](.config/ghostty/config) sets Menlo, GitHub Dark Colorblind, spacing, and a cursor-warp animation. Ghostty also reads `~/Library/Application Support/com.mitchellh.ghostty/config` after the linked file. If **Cmd+,** opens that copy, check both for conflicting settings.

```fish
ghostty +list-fonts
ghostty +show-config
ghostty +validate-config
```

Use the font family name from `+list-fonts`. Reload with **Cmd+Shift+,** and open a new tab to see padding changes.
