// The content of every `Page` and the small
// building blocks the panels share.
import DuskCore
import SwiftUI

/// Content of one sheet. `show(nil)` closes, `show(page)` switches; `jump` scrolls the
/// transcript to a message index. Requests go through `vm.execute(_:success:)`, closing on
/// success.
///
/// On iPhone the short pages open at half height and the forms at full height; on iPad the
/// system shows the same content as a form sheet.
struct Sheet: View {
    let page: Page
    let s: Snapshot
    let vm: ChatViewModel
    let jump: (Int) -> Void
    let show: (Page?) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(Dusk.text(22, .semibold))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button { show(nil) } label: {
                        Glyph("x", size: 18, color: Dusk.muted)
                            .frame(width: 44, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(uiString("close", table: .common))
                }
                .padding(.leading, 6)
                .padding(.bottom, 16)
                content
            }
            .padding(EdgeInsets(top: 24, leading: 18, bottom: 24, trailing: 18))
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(page)
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationBackground(Dusk.surface)
        .modifier(FormSizing())
        .preferredColorScheme(.dark)
    }

    private var title: String {
        switch page {
        case .projects: uiString("projects", table: .common)
        case .changes: uiString("changes", table: .activity)
        case .navigator: uiString("navigator", table: .chat)
        case .model: uiString("model", table: .composer)
        case .effort: uiString("effort", table: .composer)
        case .context: uiString("context", table: .common)
        case .settings, .provider: uiString("settings", table: .common)
        case .chat: s.title
        case .rename: uiString("chat_title", table: .chat)
        case .delete: uiString("delete_question", table: .chat)
        case .prompts: uiString("examples", table: .composer)
        case .terminal: uiString("terminal", table: .common)
        case .permissions: uiString("permissions", table: .terminal)
        }
    }

    /// Lists open at half height; anything with a text field needs the room above the keyboard.
    private var detents: Set<PresentationDetent> {
        switch page {
        case .effort, .chat, .delete, .prompts, .permissions: [.medium, .large]
        default: [.large]
        }
    }

    private func run(_ request: Request) {
        vm.execute(request) { show(nil) }
    }

    private var permissions: some View {
        SheetOption(icon: "terminal_window", title: uiString("permissions", table: .terminal), hint: uiString(vm.commands.mode.title, table: .terminal)) {
            show(.permissions)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .navigator:
            MessageIndex(s: s) { index in
                show(nil)
                jump(index)
            }
        case .model:
            if s.remote {
                SheetOption(icon: "globe", title: s.model, selected: true, hint: "Chat Completions") { show(.settings) }
                Models(endpoint: s.settings.endpoint, key: nil, vm: vm) { model in
                    var settings = s.settings
                    settings.remoteModel = model
                    run(.configure(settings: settings, remote: true, key: nil))
                }
            }
            SheetRule()
            SheetOption(icon: "gear_six", title: uiString("setup_provider", table: .composer)) { show(.provider) }
        case .effort:
            ForEach(Settings.efforts, id: \.self) { effort in
                SheetOption(icon: "gauge", title: effortTitle(effort),
                            selected: s.settings.effort == effort) {
                    var settings = s.settings
                    settings.effort = effort
                    run(.configure(settings: settings, remote: s.remote, key: nil))
                }
            }
            if s.remote, !s.settings.sendEffort { Hint(uiString("effort_disabled", table: .composer)) }
        case .context:
            ContextPanel(s: s, vm: vm, run: run)
        case .projects:
            Projects(s: s, vm: vm, show: show)
        case .changes:
            ChangeHistory(s: s)
        case .settings, .provider:
            SettingsPanel(s: s, vm: vm, connect: page == .provider) { show(nil) }
        case .permissions:
            CommandPermissions(s: s, gate: vm.commands, show: show)
        case .terminal:
            permissions
            TerminalPanel(s: s, console: vm.console, stopTool: { vm.execute(.stop) }) { show(.settings) }
        case .chat:
            SheetOption(icon: "folder", title: uiString("projects", table: .common), hint: s.project?.name) { show(.projects) }
            SheetOption(icon: "diff", title: uiString("changes", table: .activity)) { show(.changes) }
            if !s.messages.isEmpty {
                SheetOption(icon: "magnifying_glass", title: uiString("navigator", table: .chat)) { show(.navigator) }
            }
            permissions
            SheetOption(icon: "pencil", title: uiString("rename", table: .chat)) { show(.rename) }
            SheetOption(icon: "gear_six", title: uiString("settings", table: .common)) { show(.settings) }
            SheetOption(icon: "trash", title: uiString("delete", table: .common), color: Dusk.red) { show(.delete) }
        case .rename:
            RenamePage(initial: s.title) { run(.rename(text: $0)) }
        case .delete:
            Text(uiString("delete_hint", table: .chat, s.title))
                .font(Dusk.text(16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            HStack(spacing: 8) {
                Spacer()
                SheetLink(uiString("cancel", table: .common)) { show(nil) }
                SheetLink(uiString("delete_chat", table: .chat), color: Dusk.red) { run(.delete) }
            }
            .padding(.top, 16)
        case .prompts:
            ForEach([uiString("example_button", table: .composer), uiString("example_plan", table: .composer), uiString("example_pwd", table: .composer)], id: \.self) { text in
                SheetOption(icon: "terminal_window", title: text) {
                    vm.edit([vm.draft, text].filter { !$0.isBlank }.joined(separator: "\n"))
                    show(nil)
                }
            }
        }
    }
}

/// iPad: a form sheet sized for forms instead of the wide page sheet of iPadOS 18.
private struct FormSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.presentationSizing(.form)
        } else {
            content
        }
    }
}

private struct RenamePage: View {
    @State private var text: String
    let save: (String) -> Void

    init(initial: String, save: @escaping (String) -> Void) {
        _text = State(initialValue: initial)
        self.save = save
    }

    var body: some View {
        SheetField(label: uiString("title", table: .chat), value: Binding(get: { text }, set: { text = String($0.prefix(80)) }),
                   autofocus: true, submit: { if !text.isBlank { save(text) } })
        SaveButton(enabled: !text.isBlank) { save(text) }
    }
}

extension String {
    /// Empty or only whitespace.
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// 128000 as "128 000", in every language.
private func pretty(_ number: Int) -> String {
    let digits = String(abs(number))
    var out = ""
    for (index, digit) in digits.enumerated() {
        if index > 0, (digits.count - index) % 3 == 0 { out.append(" ") }
        out.append(digit)
    }
    return number < 0 ? "-" + out : out
}

extension Settings {
    /// Where the context window size came from, in words.
    var windowDescription: String {
        if autoLimit <= 0 { return uiString("window_unknown", table: .context) }
        if limitSource == "family" { return uiString("window_estimate", table: .context, pretty(autoLimit)) }
        return uiString("server_limit", table: .context, pretty(autoLimit))
    }
}

/// The name of a reasoning effort from `Settings.efforts`; an unknown value as it is.
func effortTitle(_ effort: String) -> String {
    switch effort {
    case "low": uiString("effort_low", table: .composer)
    case "medium": uiString("effort_medium", table: .composer)
    case "high": uiString("effort_high", table: .composer)
    case "xhigh": uiString("effort_xhigh", table: .composer)
    case "max": uiString("effort_max", table: .composer)
    default: effort
    }
}

/// Page.context: what the next request is made of, and the history policy of the chat.
private struct ContextPanel: View {
    let s: Snapshot
    let vm: ChatViewModel
    let run: (Request) -> Void
    @State private var policy: Policy

    init(s: Snapshot, vm: ChatViewModel, run: @escaping (Request) -> Void) {
        self.s = s
        self.vm = vm
        self.run = run
        _policy = State(initialValue: s.policy)
    }

    var body: some View {
        let usage = vm.estimate ?? s.usage
        let limit = s.settings.autoLimit
        let parts: [(label: String, count: Int, color: Color)] = [
            (uiString("system_instruction", table: .settings), usage.system, Dusk.amber),
            (uiString("tools", table: .context), usage.tools, Dusk.mint),
            ("MCP", usage.mcp, Dusk.muted),
            (uiString("history", table: .context), usage.history, Dusk.iris),
            (uiString("project_instructions", table: .projects), usage.project, Dusk.mint),
            (uiString("chat_notes", table: .context), usage.note, Dusk.amber),
            (uiString("tool_results", table: .context), usage.live, Dusk.secondary),
            (uiString("draft", table: .composer), usage.draft, Dusk.red),
        ]
        let total = usage.total
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(pretty(total))
                .font(Dusk.text(28, .semibold))
                .foregroundStyle(limit > 0 && total > limit ? Dusk.red : Dusk.ink)
            Text(limit > 0 ? uiString("tokens_limit", table: .context, pretty(limit)) : uiString("tokens", table: .context))
                .font(Dusk.text(16))
                .foregroundStyle(Dusk.secondary)
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    if part.count > 0 {
                        part.color.frame(width: geometry.size.width * CGFloat(part.count) / CGFloat(max(total, 1)))
                    }
                }
            }
        }
        .frame(height: 10)
        .background(Dusk.raised)
        .clipShape(Capsule())
        .padding(.horizontal, 6)
        .padding(.vertical, 18)
        .accessibilityHidden(true)
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            HStack(spacing: 10) {
                Circle().fill(part.color).frame(width: 9, height: 9)
                Text(part.label).font(Dusk.text(16)).frame(maxWidth: .infinity, alignment: .leading)
                Text(pretty(part.count)).font(Dusk.text(16)).foregroundStyle(Dusk.secondary).monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        }
        Hint(s.settings.windowDescription)
        if limit > 0 {
            let free = limit - total - usage.reserve
            Text(uiString("tokens_available", table: .context, pretty(free), pretty(usage.reserve)))
                .font(Dusk.text(14))
                .foregroundStyle(free < 0 ? Dusk.red : Dusk.mint)
                .padding(.horizontal, 6)
        }
        Hint(uiString("context_selection", table: .context, usage.omitted, usage.pinned))
        if let meter = reported { Hint(uiString("reported_usage", table: .diagnostics, meter.input, meter.output)) }

        SheetSection(uiString("context_history", table: .context))
        ForEach([0, 10, 3, -1], id: \.self) { turns in
            SheetOption(title: turns == 0 ? uiString("all_history", table: .context) : turns == -1 ? uiString("pins_only", table: .context) : uiPlural("last_turns", count: turns, table: .context),
                        selected: policy.turns == turns) { policy.turns = turns }
        }
        SheetToggle(title: uiString("auto_trim", table: .context),
                    enabled: Binding(get: { policy.threshold > 0 }, set: { policy.threshold = $0 ? 85 : 0 }))
        if policy.threshold > 0 {
            Hint(uiString("trim_at", table: .context, policy.threshold))
            Slider(value: Binding(get: { Double(policy.threshold) }, set: { policy.threshold = Int($0) }), in: 50...95, step: 5)
                .padding(.horizontal, 6)
                .accessibilityLabel(uiString("auto_trim", table: .context))
        }
        ContextSummary(s: s, vm: vm, policy: policy) { policy = $0 }
        SheetField(label: uiString("chat_notes", table: .context),
                   value: Binding(get: { policy.note }, set: { policy.note = String($0.prefix(12000)) }), multiline: true)
        Hint(uiString("context_policy_hint", table: .context))
        SaveButton(enabled: policy != s.policy) { run(.context(chat: s.active, policy: policy)) }
        Hint(uiString("context_hint", table: .context))
            .onChange(of: s.policy) { _, saved in policy = saved }
            .onChange(of: s.active) { policy = s.policy }
    }

    /// Token counts the provider reported for the last answer.
    private var reported: (input: String, output: String)? {
        guard let detail = s.messages.last(where: { $0.role == "assistant" })?.detail, detail.hasPrefix("dusk.meter:") else { return nil }
        let parts = detail.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        return parts.count == 4 ? (String(parts[1]), String(parts[2])) : nil
    }
}

/// A small muted heading inside a sheet.
struct SheetSection: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Dusk.text(13, .medium))
            .foregroundStyle(Dusk.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 0))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A tappable row with an optional icon, a hint line and a check mark when selected.
struct SheetOption: View {
    var icon: String?
    let title: String
    var color: Color = Dusk.ink
    var selected = false
    var hint: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon { Glyph(icon, size: 21, color: selected ? Dusk.amber : color) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Dusk.text(16)).foregroundStyle(selected ? Dusk.amber : color).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let hint {
                        Text(hint).font(Dusk.text(13)).foregroundStyle(Dusk.muted).multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected { Glyph("check", size: 19, color: Dusk.amber) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(selected ? Dusk.amber.opacity(0.12) : hovered ? Dusk.ink.opacity(0.05) : .clear,
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Muted explanatory text.
struct Hint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Dusk.text(13))
            .lineSpacing(3)
            .foregroundStyle(Dusk.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
    }
}

/// A labelled text field. The label stays above the text; the outline
/// turns amber while the field has the keyboard.
struct SheetField: View {
    enum Kind { case text, url, number, secret }

    let label: String
    @Binding var value: String
    var multiline = false
    var kind = Kind.text
    /// Monospaced text without autocorrection (commands, paths, model ids).
    var code = false
    var placeholder = ""
    /// Take the keyboard when the field appears.
    var autofocus = false
    /// Called when Return is pressed in a single-line field.
    var submit: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(Dusk.text(12))
                .foregroundStyle(focused ? Dusk.amber : Dusk.muted)
                .accessibilityHidden(true)
            field
                .font(code ? Dusk.mono(15) : Dusk.text(16))
                .foregroundStyle(Dusk.ink)
                .focused($focused)
                .accessibilityLabel(label)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(focused ? Dusk.amber : Dusk.muted.opacity(0.55), lineWidth: focused ? 2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { focused = true }
        .onAppear { if autofocus { focused = true } }
        .padding(.vertical, 5)
    }

    private var prompt: Text { Text(placeholder).foregroundStyle(Dusk.muted.opacity(0.7)) }

    @ViewBuilder private var field: some View {
        switch kind {
        case .secret:
            SecureField("", text: $value, prompt: prompt)
                .plainInput()
                .submitLabel(.done)
        case .url:
            TextField("", text: $value, prompt: prompt)
                .plainInput()
                .urlKeyboard()
                .submitLabel(.done)
        case .number:
            TextField("", text: $value, prompt: prompt)
                .numberKeyboard()
        case .text:
            if multiline {
                TextField("", text: $value, prompt: prompt, axis: .vertical)
                    .lineLimit(1...6)
                    .plainInput(code)
            } else {
                TextField("", text: $value, prompt: prompt)
                    .plainInput(code)
                    .submitLabel(submit == nil ? .done : .go)
                    .onSubmit { submit?() }
            }
        }
    }
}

private extension View {
    /// No capitals and no autocorrection, for keys, addresses and code.
    @ViewBuilder func plainInput(_ on: Bool = true) -> some View {
        if on {
            #if os(iOS)
            self.textInputAutocapitalization(.never).autocorrectionDisabled()
            #else
            self.autocorrectionDisabled()
            #endif
        } else {
            self
        }
    }

    func urlKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.URL).textContentType(.URL)
        #else
        self
        #endif
    }

    func numberKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }
}

/// A row with a title and a switch.
struct SheetToggle: View {
    let title: String
    @Binding var enabled: Bool

    var body: some View {
        Toggle(title, isOn: $enabled)
            .font(Dusk.text(15))
            .tint(Dusk.amber)
            .padding(6)
            .frame(minHeight: 44)
    }
}

/// The full-width Save button at the bottom of a form.
struct SaveButton: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(uiString("save", table: .common))
                .font(Dusk.text(15, .medium))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Dusk.amber)
        .foregroundStyle(enabled ? Dusk.panel : Dusk.muted)
        .disabled(!enabled)
        .padding(.top, 16)
    }
}

/// A text-only button.
struct SheetLink: View {
    let title: String
    var color: Color = Dusk.amber
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, color: Color = Dusk.amber, action: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Dusk.text(14, .medium))
                .foregroundStyle(isEnabled ? color : Dusk.muted.opacity(0.6))
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A filled button for the main action of a dialog or panel.
struct SheetButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Dusk.text(14, .medium))
                .foregroundStyle(isEnabled ? Dusk.panel : Dusk.muted)
                .padding(.horizontal, 22)
                .frame(minHeight: 40)
                .background(isEnabled ? Dusk.amber : Dusk.ink.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A thin separator in the palette's line colour.
struct SheetRule: View {
    var body: some View {
        Rectangle().fill(Dusk.line).frame(height: 1).frame(maxWidth: .infinity)
    }
}

/// One choice out of a few, side by side. `current` may be -1 for none.
struct SheetSegment: View {
    let labels: [String]
    let current: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                let selected = index == current
                Button { choose(index) } label: {
                    Text(label)
                        .font(Dusk.text(14))
                        .foregroundStyle(selected ? Dusk.amber : Dusk.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Dusk.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Dusk.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A scroll area that is as tall as its content up to `maxHeight`.
/// `flexible` lets a tight parent shrink it further.
struct BoundedScroll<Content: View>: View {
    let maxHeight: CGFloat
    var axes: Axis.Set = .vertical
    var bottom = false
    var flexible = false
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        let limit = min(max(height, 1), maxHeight)
        ScrollView(axes) {
            content()
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: ContentHeight.self, value: geometry.size.height)
                })
        }
        .defaultScrollAnchor(bottom ? .bottom : .top)
        .onPreferenceChange(ContentHeight.self) { height = $0 }
        .frame(minHeight: flexible ? 0 : limit, maxHeight: limit)
    }
}

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
