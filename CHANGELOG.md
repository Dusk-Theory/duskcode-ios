# Changelog

## Unreleased

### Agent workflow

- Team mode gives the lead read access to project files and an editable task board. The lead can delegate open tasks to background agents by ID and send follow-ups to an existing thread. The user's tool switches and approval settings still apply.
- The inspector can filter active agents, displays their thread IDs and groups the details of an expanded agent. Ambiguous nicknames cannot route a message to the wrong agent.
- Streaming tool calls reject conflicting IDs and invalid indices. Chat Completions accepts JSON object arguments in both streamed and ordinary responses. A malformed argument object stops the batch before execution.
- The live activity row separates the current step from elapsed time and token usage.

### Providers

- Profiles can use a single proxy or a pool of up to 32 entries. An exchange keeps its chosen route across tool rounds. The model catalog respects each profile's proxy settings.
- Switching providers within a chat now selects the profile even when two providers share the same URL. Keyless chats suppress stored bearer keys.
- Editing the provider URL, key, keyless switch or proxy list invalidates stale discovery results.

### Terminal and device

- Build 6 probes the system shell in supported guest environments before choosing a backend for interactive lines, model requests and background jobs. Setup shows the shell path and APT availability. Commands never replay on fallback.

- Tab completion refreshes executable names from the a-Shell package directories. Perl and manual-page search paths use path components.
- Setup reports possible Nyxian runtime or APT/dpkg environment signals separately from host integrity. These hints never grant capabilities.

### Distribution

- Tag pushes run the core tests and produce an unsigned arm64 IPA plus SHA-256 checksum in GitHub Actions. Local builds use the same packaging script.

## 0.9.3 (5) development baseline

- Live subagents, background shell jobs and queued messages with attachments.
- Bundled a-Shell commands and dash, isolated per-line environment and working directory.
- Chat approvals, keyboard dismissal, notification sounds and updated welcome and transcript views.
