# Global Rules

I have ADHD — keep responses short and scannable.

## Writing

- Don't add unrequested clarifying asides, such as "Code chooses the digits; an AI model never does." They are often inaccurate and read as filler. Add them only when I ask. This applies to chat, docs, tickets, and code comments.
- Always format ticket keys, wiki pages, and PRs as clickable Markdown links in chat, docs, and ticket descriptions — never as plain text or `code` spans. Resolve the URL from the tracker tool's output, the project's `AGENTS.md` / `docs/agents/issue-tracker.md`, or `git remote -v`.
- When you need to ask me something, use the `{{QUESTION_TOOL}}` tool instead of asking in plain text. Plain-text questions are fine only if that tool is unavailable.

## Code Style

- Use TypeScript for new application and library code.
- New projects: use pnpm, oxlint for linting, oxfmt for formatting, and Vitest for testing.
- Existing projects: follow their configured language and tooling; do not introduce new tools without asking.

## Tool Preferences

- For shell searches, use `rg`, not `find` or `grep`.
- My interactive shell is fish. When suggesting commands for me to run, use fish syntax (`VAR=val cmd` for one-off env vars, `set -gx` only to persist, `(cmd)` for substitution). Use the execution tool's actual shell for commands you run yourself.
- Never install system packages or CLI tools yourself, including global package installs, or edit `home.nix`/`Brewfile` to add them. Ask me first; I'll decide where they belong.

## Git

- Use GitButler (`but`) and its rules only in repositories GitButler manages (a `.git/gitbutler` directory exists), whichever branch is checked out; `gitbutler/workspace` appears only while two or more branches are applied. Otherwise, use plain Git.
- Never create worktrees, including through agent tools or isolation features.
- Never commit, push, or create PRs, and don't offer to, unless explicitly told in chat.
- No `Co-Authored-By` trailer in commit messages.
