## Dotfiles

- `~/.claude/` (settings, CLAUDE.md, rules, skills, output styles, statusline) is symlinked from `~/dotfiles/.claude/`. Edits land in that repository.
- Individual skills and `rules/gitbutler.md` may link onward to other repositories (most link to `~/work/personal/skills`, managed by its `setup.sh`). Check symlink targets and edit the source file.

## Repo agent instructions

- Put a repo's agent instructions in `AGENTS.md` only. Don't add a `CLAUDE.md` that points to it; Claude Code reads `AGENTS.md` when no `CLAUDE.md` exists.
