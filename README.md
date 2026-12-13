# Dotfiles

My macOS development environment: shell tools, terminal workspaces, coding agents, editor preferences, and keyboard shortcuts. The Nix flake targets Apple Silicon (`aarch64-darwin`).

- **[Setup and maintenance](SETUP.md)** — installation, another macOS account, authentication, and updates.
- **[Daily workflow](WORKFLOW.md)** — working in Rex, reading Markdown with Glow, and reviewing changes in Leaf.
- **[Keyboard shortcuts](KEYBOARD_SHORTCUTS.md)** — Leaf navigation and Ghostty settings.

## How it fits together

I use **Rex** for terminal sessions, with shells, coding agents, and development servers in separate panes. The GitButler plugin lets me pick a branch, commit, or changed file in Rex and open its diff in **Leaf**.

For a quick Markdown preview, I run `glow README.md`. For longer documents, I use `leaf README.md` to search, follow the outline, and bookmark a spot.

## What's in this repository

| Location | Purpose |
| --- | --- |
| [`flake.nix`](flake.nix), [`flake.lock`](flake.lock) | Pinned Nix/Home Manager inputs and per-account configurations. |
| [`.config/home-manager/home.nix`](.config/home-manager/home.nix) | CLI tools, fish shell/functions, Starship prompt, SSH, Git authentication/signing, and Nerd Fonts. |
| [`Brewfile`](Brewfile) | Homebrew packages, apps, fonts, and other Bundle-managed tools. |
| [`.stowrc`](.stowrc) | Links repo-managed dotfiles into `$HOME`; excludes documentation and Home Manager's Git config. |
| [`.config/rex/plugins/gitbutler/`](.config/rex/plugins/gitbutler/) | GitButler commands for the Rex palette. [Setup](SETUP.md#8-set-up-rex-glow-and-leaf) covers loading the plugin. |
| [`.config/leaf/config.toml`](.config/leaf/config.toml) | Reader width, Markdown colors, outline, diff wrapping, and plan navigation. |
| [`.config/ghostty/`](.config/ghostty/) | Menlo font, GitHub Dark Colorblind theme, spacing, and cursor-warp shader. |
| [`.config/karabiner/`](.config/karabiner/) | Caps Lock → Command+Control+Option+Shift (Hyper). |
| [`.config/opencode/`](.config/opencode/) | OpenCode settings, agents, commands, and instructions. |
| [`.claude/`](.claude/) | Claude Code settings, instructions, status line, and hooks for Rex and Leaf. |
| [`.codex/`](.codex/) | Codex configuration. |
| [`agent-rules/`](agent-rules/) | Source for the Claude, Codex, and OpenCode global rules. Edit here, then run `agent-rules/build.sh`. |
| [`.config/zed/`](.config/zed/), [`iterm2/`](iterm2/) | Editor and alternative terminal settings. |
| [`.config/nix/`](.config/nix/) | Nix client configuration. |

## Configuration ownership

- **Home Manager** generates fish, Starship, SSH, and Git configuration. Edit `home.nix`, then apply it.
- **GNU Stow** links the other configuration files to this checkout. Editing a linked file normally changes the repo directly.
- **Homebrew Bundle** records the selected package inventory. Review `brew bundle dump --force` changes before committing.

## Inspiration and attribution

Ghostty uses [Mark Jaquith's cursor-warp shader](https://github.com/markjaquith/dotfiles/blob/main/home/.config/ghostty/shaders/cursor_warp.glsl). His [Ghostty configuration](https://github.com/markjaquith/dotfiles/blob/main/home/.config/ghostty/config) also inspired the spacing and cursor settings.
