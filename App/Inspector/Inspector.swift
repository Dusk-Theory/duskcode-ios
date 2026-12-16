// The side panel, after the original's inspector column
// (clients/desktop/src/columns/inspector): the chat's modules one under another, each a row
// with its icon, name and one line, then where the chat works, folded at the foot. A light
// module unfolds under its row; a heavy one opens a screen of the whole panel with Back.
// The compact layout slides it in from the trailing edge (`SlidingDrawer`), the regular
// one shows it as an inspector column (`Workspace`).
import DuskCore
import SwiftUI

struct Inspector: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// The chat's background jobs; empty until the jobs lane provides them.
    let jobs: [BackgroundJob]

    /// The heavy module whose screen is open, kept while it has nothing to show.
    @State private var screen: InspectorModule?
    /// Light modules folded by the user, by key, as the original keeps them.
    @AppStorage("inspector.folded") private var folded = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The original's column: 300 wide, at least 260, at most 40 % of the window, which
    /// is about 400 on an iPad.
    static let width: CGFloat = 300
    static let minWidth: CGFloat = 260
    static let maxWidth: CGFloat = 400
    /// The drawer of the compact layout: as wide as the phone lets, up to this.
    static let drawerWidth: CGFloat = 360
    /// How long a screen takes to slide over the list, or the list back.
    private static let slide = 0.18

    var body: some View {
        let content = InspectorContent(s, usage: vm.estimate, jobs: jobs)
        // A screen whose module has nothing for this chat, or turned light, gives way to
        // the list (the original's `right_screen_shown`).
        let shown = screen.flatMap { content.hasContent($0) && content.heavy($0) ? $0 : nil }
        VStack(spacing: 0) {
            ZStack {
                list(content)
                    .offset(x: shown == nil || reduceMotion ? 0 : -0.28 * Self.width)
                    .opacity(shown == nil ? 1 : 0)
                    .accessibilityHidden(shown != nil)
                if let shown {
                    ModuleScreen(module: shown, s: s, vm: vm, content: content) { move(to: nil) }
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                }
            }
            .clipped()
            InspectorFooter(s: s, vm: vm)
        }
        .foregroundStyle(Dusk.ink)
        .tint(Dusk.amber)
        .onChange(of: s.active) { screen = nil }
    }

    private func list(_ content: InspectorContent) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(content.modules) { module in
                    let heavy = content.heavy(module)
                    let open = !heavy && !isFolded(module)
                    ModuleRow(module: module, summary: module.summary(content, s: s), heavy: heavy, open: open) {
                        heavy ? move(to: module) : fold(module)
                    }
                    if open {
                        ModuleBody(module: module, s: s, content: content)
                            .padding(.bottom, 10)
                            .entrance(.rise)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func move(to module: InspectorModule?) {
        withAnimation(reduceMotion ? Motion.still : .easeOut(duration: Self.slide)) { screen = module }
    }

    private func isFolded(_ module: InspectorModule) -> Bool {
        folded.split(separator: ",").contains { $0 == module.rawValue }
    }

    private func fold(_ module: InspectorModule) {
        var keys = Set(folded.split(separator: ",").map(String.init))
        if keys.remove(module.rawValue) == nil { keys.insert(module.rawValue) }
        withMotion(Motion.smooth) { folded = keys.sorted().joined(separator: ",") }
    }
}

/// A module's row: its icon, name and one line, and a chevron that points down while its
/// body is unfolded, right when it folds or opens a screen.
private struct ModuleRow: View {
    let module: InspectorModule
    let summary: String?
    let heavy: Bool
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.tap)
            action()
        } label: {
            HStack(spacing: 12) {
                Glyph(module.icon, size: 18, color: Dusk.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(module.title)
                        .font(Dusk.text(15, .medium))
                        .lineLimit(1)
                    if let summary {
                        Text(summary)
                            .font(Dusk.text(12))
                            .foregroundStyle(Dusk.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Glyph(open ? "caret_down" : "caret_right", size: 13, color: Dusk.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .contentShape(.rounded(.medium))
        }
        .buttonStyle(.pressable(.row))
        .duskHover()
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityValue(heavy ? "" : uiString(open ? "unfolded" : "folded", table: .chat))
        .accessibilityIdentifier("inspector.\(module.rawValue)")
    }
}

/// A heavy module as the panel's screen: Back and its name on top, its body under them.
private struct ModuleScreen: View {
    let module: InspectorModule
    let s: Snapshot
    let vm: ChatViewModel
    let content: InspectorContent
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    Haptics.play(.tap)
                    back()
                } label: {
                    HStack(spacing: 3) {
                        Glyph("caret_right", size: 13, color: Dusk.muted).scaleEffect(x: -1)
                        Text(uiString("back", table: .setup)).font(Dusk.text(13))
                    }
                    .foregroundStyle(Dusk.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(.rounded(.medium))
                }
                .buttonStyle(.pressable(.row))
                .duskHover()
                .keyboardShortcut(.cancelAction)
                Text(module.title)
                    .font(Dusk.text(15, .medium))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            ScrollView {
                ModuleScreenBody(module: module, s: s, vm: vm, content: content)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
            }
        }
        .background(Dusk.panel)
    }
}
