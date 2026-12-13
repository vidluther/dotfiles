---
name: pr-writing
description: Use when drafting or editing a pull request title or description, including Jira-backed changes.
---

# Write a pull request

For Jira work, use `<type>(<ticket-key>): <summary>`. Choose the type from the repository's release conventions. Copy the Jira summary verbatim, removing only a leading `[repo-name]` prefix. Without a ticket, follow the repository's title convention.

Open the description with:

- **Why:** What breaks without this change? Quote the exact error when available.
- **Benefit:** What improves after the change?

Fill out the repository's PR template, using its matching sections where possible. Report the checks actually run.

Check the title, body, links, and pasted logs for unrelated ticket keys. Keep those references in Jira so automation doesn't transition other tickets.
