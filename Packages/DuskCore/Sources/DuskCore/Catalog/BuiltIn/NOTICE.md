# Built-in skills and agents

Duskcode for iOS ships these skills and agents in the app. They are read-only: the user
switches them on and off in Settings › Agent › Skills and Settings › Agent › Agents, and
imports their own beside them.

- Skills `systematic-debugging`, `test-driven-development` and `spike` come from the
  Duskcode Workshop pack `duskcode-engineering`; `token-thrift` from Dusk Code's
  `resources/skills`.
- Agents `scout` and `code-reviewer` come from Dusk Code's `resources/agents`;
  `qa-engineer` from the Duskcode Workshop pack `duskcode-testing-agents`. The agent
  `general` has no file: it is the app's master system prompt.

All of them are Duskcode's own work under the MIT license in `LICENSE` beside this file
(Copyright (c) 2026 Neil Ermak). Their texts were adapted to this app's tools: `terminal`
for `run_command`, no git or background commands, no links to agents a single level of
agents cannot reach.
