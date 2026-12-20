# Duskcode for iOS and iPadOS

An on-device coding agent for iPhone and iPad. It talks to any OpenAI-compatible model server and by default runs commands in an embedded [a-Shell](https://github.com/holzschu/a-shell) (`dash` on [ios_system](https://github.com/holzschu/ios_system)) inside the app, with Python, Perl, Lua, vim, curl, ssh and git (`lg2`); no other app, Shortcut or companion server is needed.

Native Swift and SwiftUI, iOS 17+, version 0.9.3, in development. It started as a port of [Duskcode for Android](https://github.com/DroBov1Tya/duskcode-android).

<p>
  <img src="docs/screenshots/iphone-chat-worked-for.png" width="240" alt="A finished turn folded into Worked for, with file chips and the answer">
  <img src="docs/screenshots/iphone-live-turn.png" width="240" alt="A live turn: the running command and the step title with time and tokens">
  <img src="docs/screenshots/iphone-inspector.png" width="240" alt="The inspector: agents, files, changes, todo and jobs">
</p>

## Quickstart

```sh
brew install xcodegen cmake gnupg   # plus Xcode; build-python.sh also needs a Python 3.14 on the Mac
scripts/build-native.sh             # shell frameworks from verified sources (about 7 min on Apple silicon)
scripts/build-python.sh             # Python 3.14 for the shell (needs ios_system from the step above)
scripts/build-ashell.sh             # a-Shell's Perl library, man pages and bmake files
xcodegen generate                   # writes DuskCode.xcodeproj and App/Info.plist from project.yml
open DuskCode.xcodeproj             # scheme DuskCode, any iPhone or iPad with iOS 17+
```

Then in the app: **Connect** (or Settings › Models › Add provider), enter the server's `…/v1` URL and key, tap **Check and list models**, pick a model and save. Details in [Connecting a model](#connecting-a-model).

## Features

- **Chat with an agent** that streams its reasoning and answer (SSE), calls tools, and folds each finished turn into one line: `Worked for 32s · 158.4k tokens`, the changed files as chips (`slug.py +16 −0`), then the answer.
- **Built-in terminal**: the same shell the agent uses, in a SwiftTerm view. The workspace lives in `Documents/workspace` and shows in the Files app.
- **Tools**: shell commands (foreground or background), file read, list, search, edit and write, a task board, web fetch and search (DuckDuckGo, Brave, SearXNG), image search and display, open URL, and MCP servers added as connectors.
- **Parallel sub-agents** through `ask_agent`, each with its own context and tool list.
- **Skills and agents** as folders with a `SKILL.md` or `AGENT.md`: four skills and three agents ship built in; import more from Files.
- **Modes** Main, Plan, Orchestrator and Team; **access modes** Manual approve, Auto-run and Full access, per chat or as the default.
- **Inspector** with Overview, Agents, Files, Changes (per-step diffs), Todo and Jobs: a sheet on iPhone, a column on iPad.
- Projects with a folder and an `AGENTS.md` / `CLAUDE.md`, scheduled runs, Shortcuts, artifacts, chat search, pinned messages, chat branching, Markdown, English and Russian UI.

## The harness

What happens around the model during a turn.

<p>
  <img src="docs/screenshots/iphone-activity-expanded.png" width="240" alt="The Worked for fold opened: each step with its title, command and exit code">
  <img src="docs/screenshots/iphone-queued-message.png" width="240" alt="A message queued during a turn, with Remove, Send now and Edit">
  <img src="docs/screenshots/iphone-terminal.png" width="240" alt="The terminal: ls -l and python3 in the chat folder">
</p>

**Activity feed.** The model writes at most one line before a group of tool calls and gives every call a `description` of 5–10 words (up to 120 characters). The feed shows that line and the step titles instead of raw tool names. The live row below reads `Benchmark slugify on lon… · 18s · 22.9k tokens · step 1` and swaps its title as the next step starts. When the turn ends the steps fold into **Worked for**; tap it to see every step with its command, tool and exit code.

**Tools.** `ToolCatalog.standard` offers, in order:

| Tool | What it does |
|---|---|
| `terminal` | runs a `dash` command in the chat folder; `background: true` starts a job and returns its `job_id` |
| `jobs` | `list`, `status`, `output` and `cancel` for background jobs; keeps 32 KiB per stream |
| `read_file`, `list_dir`, `search_files` | read the workspace |
| `edit_file`, `write_file` | change it; every change shows in Changes with a diff |
| `tasks` | the chat's task board (the Todo module and the strip above the composer) |
| `web_fetch`, `web_search`, `image_search`, `display_image`, `open_url` | the web |
| `load_skill`, `ask_agent` | the skill and agent catalog |

MCP tools appear as `server__tool`. A sub-agent also gets `message_parent` and `agent_state`.

**Background jobs.** Up to 8 jobs per chat and 64 in the app; one command is at most 16 KiB. A running foreground command has a **To background** button. Jobs and their timers show in the inspector's Jobs module.

**Sub-agents.** `ask_agent` starts a helper with the agent's `AGENT.md` as its system prompt, in a context of its own, with the tools it names and never more than the chat has. Several can run at once; each reports back into the chat (`Beryl-2b finished`). An agent cannot ask another agent. In Manual approve its commands still ask you, and a scheduled run gives it only reading tools.

**Queued messages.** A message sent during a turn waits above the composer; hold it for **Remove**, **Send now** or **Edit**.

**Access modes** (the Mode and access sheet, or Settings › Safety › Approvals for the default):

| Mode | Behaviour |
|---|---|
| Manual approve | approve each command once; its output goes to the agent automatically |
| Auto-run | run commands automatically, ask before sharing output |
| Full access | run commands and share output without asking; turning it on first shows what that exposes |

Scheduled and Shortcuts runs have nobody to approve anything, so they refuse commands unless the chat has Full access.

<p>
  <img src="docs/screenshots/ipad-inspector.png" width="740" alt="iPad: chat list, a live turn with a running command, and the inspector column">
</p>

## Modes

<img src="docs/screenshots/iphone-mode-and-access.png" width="240" align="right" alt="The Mode and access sheet">

| Mode | Tools | Prompt |
|---|---|---|
| Main | every tool of the chat | [`main.md`](Packages/DuskCore/Sources/DuskCore/Modes/BuiltInModes/main.md) |
| Plan | `read_file`, `list_dir`, `search_files`, `web_fetch`, `web_search`, `image_search`, `load_skill`, `tasks`; reads the project and writes a plan, changes nothing | [`plan.md`](Packages/DuskCore/Sources/DuskCore/Modes/BuiltInModes/plan.md) |
| Orchestrator | `ask_agent`, `load_skill`, `tasks`; hands the work to agents and checks their reports | [`orchestrator.md`](Packages/DuskCore/Sources/DuskCore/Modes/BuiltInModes/orchestrator.md) |

Each mode file has a `{shared_rules}` line that [`shared.md`](Packages/DuskCore/Sources/DuskCore/Modes/BuiltInModes/shared.md) replaces. A mode only narrows what the chat may do; the access mode still decides what asks you.

<br clear="right">

## Skills and agents

<p>
  <img src="docs/screenshots/iphone-skills.png" width="240" alt="Settings › Skills: the four built-in skills">
  <img src="docs/screenshots/iphone-agents.png" width="240" alt="Settings › Agents: general and the three built-in agents">
</p>

A **skill** is a folder with a `SKILL.md`: instructions the agent loads with `load_skill` when a task matches its description. Nothing in a skill runs by itself, and a skill never changes the chat's tools or access. Import a folder or a `.zip` from Files, up to 2 MiB and 200 files.

An **agent** is a folder with an `AGENT.md` whose front matter names its tools and skills and whose body is its system prompt. Only the user creates and changes agents (Settings › Agents › New agent, or import); the model has no tool for it. Up to 50 user agents.

Built in ([`Catalog/BuiltIn`](Packages/DuskCore/Sources/DuskCore/Catalog/BuiltIn), MIT); each can be switched off in Settings › Skills or Settings › Agents:

| Name | Kind | Use |
|---|---|---|
| `systematic-debugging` | skill | find the root cause of a bug, failing test, crash or wrong output before changing code |
| `test-driven-development` | skill | build a feature or fix a bug test first, in short red, green, refactor cycles |
| `spike` | skill | answer one open technical question with a small disposable experiment |
| `token-thrift` | skill | spend fewer tokens and steps: when to think, what to read, how to batch tool calls |
| `general` | agent | works like the chat itself, with its system prompt and tools, in a context of its own |
| `scout` | agent | read-only scouting before a change (`read_file`, `list_dir`, `search_files`, `load_skill`) |
| `code-reviewer` | agent | independent defect review of a change; loads `systematic-debugging`, may run commands |
| `qa-engineer` | agent | acceptance and regression check against observable behaviour; loads TDD and debugging |

## How the system prompt is assembled

<p>
  <img src="docs/screenshots/iphone-settings-agent.png" width="240" alt="Settings › Agent: models, tools, connectors, system prompt, modes, skills, agents">
  <img src="docs/screenshots/iphone-system-prompt.png" width="240" alt="Settings › System prompt and the notes the app always adds">
</p>

In this order:

1. **Master prompt** from Settings › System prompt (up to 20,000 characters; the default is a short Russian text; clear the field to send none).
2. **Mode prompt**: `BuiltInModes/<mode>.md` with `shared.md` in place of `{shared_rules}` ([`ModePrompts.swift`](Packages/DuskCore/Sources/DuskCore/Modes/ModePrompts.swift)), then a custom mode from the catalog and the snippets mentioned as `@name`, capped at 32 KiB ([`TurnSettings.swift`](Packages/DuskCore/Sources/DuskCore/Config/TurnSettings.swift)).
3. **Context**: the colour-label guide, the project's `AGENTS.md` or `CLAUDE.md` (labelled as repository text) and the chat's notes ([`DefaultContextPlanner.swift`](Packages/DuskCore/Sources/DuskCore/Context/DefaultContextPlanner.swift)).
4. **App notes**, always last, so user text cannot remove or follow them: the chat's folder, the date and time, a Full access note, an unattended-run note, the rule for step descriptions, then the task board ([`Engine+Turn.swift`](Packages/DuskCore/Sources/DuskCore/Engine/Turn/Engine+Turn.swift), [`SystemPrompt.swift`](Packages/DuskCore/Sources/DuskCore/Prompts/SystemPrompt.swift)).

Tool descriptions travel with the request, not in the prompt. A sub-agent's brief ([`AgentBrief.swift`](Packages/DuskCore/Sources/DuskCore/Catalog/Tools/AgentBrief.swift)) is its `AGENT.md` body (the master prompt for `general`), a note on what it may reach, the "Rules for every agent" and a hint at its skills.

## Connecting a model

<img src="docs/screenshots/iphone-provider.png" width="240" align="right" alt="Add provider: a local server on 127.0.0.1 with its model listed">

Any server that speaks OpenAI Chat Completions works, hosted or on your own network.

| Field | Notes |
|---|---|
| Name | shown in the model picker |
| URL | the base ending in `/v1`; the app calls `POST {url}/chat/completions` and `GET {url}/models` |
| API key | optional; kept in the iOS Keychain on this device only. Turn on **No key needed** for servers without one |
| Server on my network (http) | allows plain `http` to loopback, private (RFC 1918, ULA) and link-local addresses and `.local` names; anything else needs `https` |
| Check and list models | sends the key to the server and lists its models before anything is saved |

Streaming is on by default (Settings › Models › Stream responses); `reasoning_content` and `reasoning` deltas show as thinking. The reasoning-effort slider's **Default** sends no effort, and a server that refuses a level gets the request again without it. Before saving, the app asks you to confirm that chats, system prompt included, will go to that host.

<br clear="right">

## Build and test

Requirements: Xcode with the iOS 17+ SDK, [XcodeGen](https://github.com/yonaskolb/XcodeGen), CMake, GnuPG, Perl, and a Python 3.14 on the Mac.

| Step | Command | Output (git-ignored) |
|---|---|---|
| Shell frameworks | `scripts/build-native.sh` (`--force` to rebuild, `--only openssh,vim` for some components) | `Packages/IOSSystem/Frameworks/` |
| Python | `scripts/build-python.sh` (`--force`) | `Packages/IOSSystem/Python/` |
| a-Shell resources | `scripts/build-ashell.sh` (`--force`) | `Packages/IOSSystem/AShell/build/` |
| Xcode project | `xcodegen generate` | `DuskCode.xcodeproj`, `App/Info.plist` |

The native and Python scripts download over HTTPS, check every archive against a pinned SHA-256 (and the author's PGP key where upstream signs, keys in `scripts/native/keys`) and stop on any mismatch; `build-ashell.sh` fetches one pinned a-Shell commit. A second run without changes does nothing.

| Variable | Default | Meaning |
|---|---|---|
| `DUSK_NATIVE_WORK` | `$TMPDIR/duskcode-native` | work directory of `build-native.sh`; must be outside the repo |
| `DUSK_PYTHON_WORK` | `$TMPDIR/duskcode-python` | work directory of `build-python.sh`; must be outside the repo |
| `DUSK_NATIVE_SIGN` | unset | codesign identity for each framework (OpenSSL is on Apple's list of SDKs that need a signature in App Store builds) |

Build, test and check:

```sh
xcodebuild -project DuskCode.xcodeproj -scheme DuskCode \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build   # or `test` for DuskCodeTests
cd Packages/DuskCore && swift test                                 # DuskCore and DuskShell on macOS
scripts/check-clean.sh                                             # layout, strings, dependency direction
```

## Project structure

```text
App/ (SwiftUI: draws, sends intents)
 │   Engine.execute(_:)  ·  Engine.updates()
 ▼
Packages/DuskCore ─┬─ DuskCore    decisions and state; Foundation and SQLite only, builds on macOS
                   └─ DuskShell   shell sessions, permissions, scripts
Packages/IOSSystem                ios_system, dash, a-Shell, OpenSSL, curl, ssh, vim, Lua, Python
```

| Part | Contents |
|---|---|
| `App/` | one folder per feature: `Chat`, `Activity`, `Inspector`, `Jobs`, `Terminal`, `Shell`, `Settings`, `Catalog`, `Providers`, … |
| `Packages/DuskCore/Sources/DuskCore/` | one folder per domain: `Engine`, `Provider`, `Tools`, `Jobs`, `Tasks`, `Agents`, `Catalog`, `Modes`, `Prompts`, `Context`, `Connectors`, `Store`, … |
| `Packages/DuskCore/Sources/DuskShell/` | `Terminal`, `Permission`, `Project`, `Script` |
| `Packages/IOSSystem/` | the shell's frameworks and resources; [`NATIVE.md`](Packages/IOSSystem/NATIVE.md) lists every component, its source and known vulnerabilities |
| `scripts/` | the build scripts above and the checks |
| `project.yml` | the XcodeGen spec; bundle id `dev.duskcode.ios` |

Dependencies point one way: `DuskCore` and `DuskShell` import no UI framework, and only `App/Shell/IOSSystemShell.swift` imports `IOSSystem`. The folder map, size rules and where new code goes are in [docs/structure.md](docs/structure.md) (in Russian).

## Limitations and honest caveats

- iOS gives no sandbox between the agent's commands and the app: commands run with the app's own access. In Full access, command output, secrets included, goes to the model server without asking.
- On stock iOS, ios_system runs commands inside the app process. The embedded Python has no `ctypes`.
- A chat runs at most 8 background jobs, and a command is capped at 16 KiB.
- Plain `http` is refused outside local networks.
- The default master prompt is in Russian; replace it in Settings › System prompt if you want another language. It tells the model to answer in the user's language.
- The screenshots in `docs/screenshots` were taken in the iOS Simulator against a local mock server, so the model's text and token counts are illustrative.

## Licence

Project code: MIT, see [LICENSE](LICENSE). Icons: [Phosphor Icons](https://phosphoricons.com), MIT, see [LICENSE-PHOSPHOR](LICENSE-PHOSPHOR). The built-in skills and agents are MIT ([NOTICE](Packages/DuskCore/Sources/DuskCore/Catalog/BuiltIn/NOTICE.md)).

Bundled third-party components keep their own licences, listed on the app's licences page in Settings and in [`OpenSourceComponent.swift`](App/About/OpenSourceComponent.swift): ios_system (BSD-3-Clause), a-Shell, dash_iOS, network_ios, bc, bmake, lg2 / libgit2 1.1.0 (GPL-2.0 with linking exception), jq, mandoc 1.14.5, UnRAR, Perl 5.34.0, OpenSSL 3.5.10 (Apache-2.0), libssh2, curl 8.24.0, libarchive 3.8.11, OpenSSH 10.6p2, Lua 5.4.9, Vim 9.2.1523 and xxd, ncurses terminfo 6.6, CPython 3.14.11 (BeeWare build), swift-markdown and swift-cmark 0.9.0, SwiftTerm 1.11.2 (MIT).

## Development and distribution

Use `dev` for integration. At release time, review the [changelog](CHANGELOG.md), bump the version and build number in `project.yml`, then squash the reviewed changes into one commit on `main`. Tag that commit. Every pushed tag containing the workflow builds an unsigned arm64 IPA and its SHA-256 checksum under Actions → iOS IPA → Artifacts. The workflow has read-only repository access. It does not publish an App Store build or create a release.

After building the dependencies in Quickstart, run `scripts/ipa.sh` to package locally. Sign the result in `build/` before installing on a device.

### Provider routes

In the provider form, enter one proxy URL per line, up to 32. Use `http://host:port` (HTTP CONNECT), `https://host:port` (CONNECT over TLS), `socks5://host:port` or `socks5h://host:port`. The app accepts `httpx` as an alias for HTTP CONNECT. Both SOCKS spellings use Apple's SOCKSv5 transport. Authenticated proxy URLs are rejected. Only use proxies you trust.

A model list request or completion picks a random entry. All tool rounds in the same completion reuse the same route. Direct failover is disabled. Clear the field to restore system routing. This setting covers provider traffic only. Terminal commands, web tools and MCP have their own network paths.

### Team on iOS

The lead reads the project, creates tasks and delegates them through `tasks` with `action: "delegate"` and the open task ID. A thread ID targets follow-ups. The board and the Agents inspector show progress. Delegation needs the tasks and agent tools enabled and an interactive turn. The lead closes tasks after reviewing replies. Automatic resumption of the desktop team queue across launches is not implemented.

### Port coverage

The iOS client uses the native application sandbox and the embedded shell. The desktop Workshop plugin runtime, arbiter approval mode, desktop screen control, desktop Git staging interface and headless CLI are outside the current iOS feature set. A container hint in Setup describes visible runtime or package-manager markers only. It cannot confirm jailbreak privileges or inspect another app's private files.

### Native shell in a guest environment

Settings → Setup shows the selected shell and whether APT answered its version check. Launch DuskCode inside the guest for it to see the guest file system. A separate installation of a container app does not expose its shell to DuskCode.

On a device with guest or modified-system indicators, DuskCode checks executable system shells in standard and rootless system paths. A probe must successfully start a child before the terminal, agent and background jobs use the native backend. APT availability is tested without installing anything. Reopen the app after changing the environment. If the probe fails, DuskCode keeps a-Shell. After a successful probe, errors from subsequent commands are returned directly so a command cannot run twice.

Native commands inherit the permissions the environment grants the app. Check the access mode before allowing an agent to run commands. The iOS workspace remains the initial folder. Interactive commands use a pseudo-terminal when available, otherwise standard input and output pipes. Guest-specific terminal behavior requires device validation.
