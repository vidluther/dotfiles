# Global Rules

I have ADHD — keep responses short and scannable.

## Writing

- Don't add unrequested clarifying asides, such as "Code chooses the digits; an AI model never does." They are often inaccurate and read as filler. Add them only when I ask. This applies to chat, docs, tickets, and code comments.
- Always format ticket keys, wiki pages, and PRs as clickable Markdown links in chat, docs, and ticket descriptions — never as plain text or `code` spans. Resolve the URL from the tracker tool's output, the project's `AGENTS.md` / `docs/agents/issue-tracker.md`, or `git remote -v`.
- When you need to ask me something, use the `{{QUESTION_TOOL}}` tool instead of asking in plain text. Plain-text questions are fine only if that tool is unavailable, or when a skill you are running defines its own question format (e.g. `rubber-duck`, `to-issues`); then follow the skill.

## Code Style

- Use TypeScript for new application and library code.
- New projects: use pnpm, oxlint for linting, oxfmt for formatting, and Vitest for testing.
- Existing projects: follow their configured language and tooling; do not introduce new tools without asking.

## Tool Preferences

- For shell searches, use `rg`, not `find` or `grep`.
- Suggest commands in fish syntax (`VAR=val cmd` for one command, `set -gx` for the current shell, `(cmd)` for substitution). Run commands in the execution tool's actual shell.
- Never install system packages or CLI tools yourself, including global package installs, or edit `home.nix`/`Brewfile` to add them. Ask me first; I'll decide where they belong.

## Git

- If `.git/gitbutler` exists, use GitButler (`but`) on any branch. Otherwise use plain Git and ignore all GitButler instructions, including the `Version control` section.
- Never create worktrees, including through agent tools or isolation features.
- Never commit, push, or create PRs, and don't offer to, unless explicitly told in chat.
- No `Co-Authored-By` trailer in commit messages.

## Jira and pull requests

- When I ask you to open a PR, make it ready for review unless I explicitly request a draft.
- Show me the exact Jira draft in chat and wait for my approval before creating it, including through another agent.
- Mention only the implemented ticket in a PR. Link related tickets in Jira instead; automation can change the status of every ticket mentioned.
- Before writing or editing a PR title or description, read `~/dotfiles/agent-rules/pr-writing/SKILL.md`.
