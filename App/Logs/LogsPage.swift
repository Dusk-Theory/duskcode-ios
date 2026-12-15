// Settings › App › Logs: the logging switch, the entries newest first with filters by
// level, category and text, sharing the shown entries as masked text, and clearing.
import DuskCore
import SwiftUI

struct LogsPage: View {
    @State private var entries: [LogEntry] = []
    @State private var filter = LogFilter()
    @State private var enabled = AppLog.enabled
    @State private var clearing = false

    /// Rows drawn at most; sharing takes every entry that matches.
    private static let shownLimit = 300

    var body: some View {
        Section {
            Toggle(uiString("logging", table: .logs), isOn: $enabled)
                .onChange(of: enabled) { _, on in
                    if !on { AppLog.log(.info, .app, "logging turned off") }
                    AppLog.enabled = on
                    if on { AppLog.log(.info, .app, "logging turned on") }
                }
        } footer: {
            Text(uiString("logging_hint", table: .logs))
        }
        .task { await reload() }
        Section {
            Picker(uiString("level", table: .logs), selection: $filter.minimum) {
                Text(uiString("level_all", table: .logs)).tag(LogLevel.debug)
                Text(uiString("level_warnings", table: .logs)).tag(LogLevel.warning)
                Text(uiString("level_errors", table: .logs)).tag(LogLevel.error)
            }
            .haptic(.select, trigger: filter.minimum)
            Picker(uiString("category", table: .logs), selection: $filter.category) {
                Text(uiString("level_all", table: .logs)).tag(LogCategory?.none)
                ForEach(LogCategory.allCases, id: \.self) { category in
                    Text(category.title).tag(LogCategory?.some(category))
                }
            }
            .haptic(.select, trigger: filter.category)
            TextField(uiString("search_logs", table: .logs), text: $filter.query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        entriesSection
        Section {
            ShareLink(item: filter.text(entries)) {
                Label(uiString("share_logs", table: .logs), systemImage: "square.and.arrow.up")
            }
            .disabled(!entries.contains(where: filter.matches))
            Button(uiString("clear_logs", table: .logs), role: .destructive) { clearing = true }
                .disabled(entries.isEmpty)
                .confirmationDialog(uiString("clear_logs_question", table: .logs), isPresented: $clearing,
                                    titleVisibility: .visible) {
                    Button(uiString("clear_logs", table: .logs), role: .destructive) { Task { await clear() } }
                }
        } footer: {
            Text(uiString("share_hint", table: .logs))
        }
    }

    private var entriesSection: some View {
        let shown = entries.reversed().filter(filter.matches)
        return Section {
            if shown.isEmpty {
                Text(uiString("no_entries", table: .logs)).foregroundStyle(Dusk.muted)
            }
            ForEach(Array(shown.prefix(Self.shownLimit).enumerated()), id: \.offset) { _, entry in
                LogRow(entry: entry)
            }
        } header: {
            HStack {
                Text(uiPlural("entries", count: shown.count, table: .logs))
                Spacer()
                Button(uiString("refresh", table: .logs)) { Task { await reload() } }
                    .font(Dusk.text(13))
            }
        }
    }

    private func reload() async {
        entries = await AppLog.store.entries()
    }

    private func clear() async {
        do {
            try await AppLog.store.clear()
        } catch {
            AppLog.log(.error, .app, "clearing the log failed: \(error)")
        }
        await reload()
    }
}

/// The page on its own, for the crash banner.
struct LogsSheet: View {
    let close: () -> Void

    var body: some View {
        NavigationStack {
            Form { LogsPage() }
                .scrollContentBackground(.hidden)
                .background(Dusk.panel)
                .navigationTitle(SettingsPage.logs.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(uiString("close", table: .common), action: close)
                    }
                }
        }
        .tint(Dusk.amber)
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(entry.level.rawValue.uppercased())
                    .font(Dusk.mono(11))
                    .foregroundStyle(tone)
                Text(entry.category.title)
                    .font(Dusk.text(12, .medium))
                    .foregroundStyle(Dusk.secondary)
                Spacer()
                Text(Date(timeIntervalSince1970: Double(entry.time) / 1000)
                    .formatted(.dateTime.day().month().hour().minute().second().locale(AppLanguage.shared.locale)))
                    .font(Dusk.text(12))
                    .foregroundStyle(Dusk.muted)
            }
            Text(entry.message)
                .font(Dusk.mono(12))
                .lineLimit(8)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var tone: Color {
        switch entry.level {
        case .debug, .info: Dusk.muted
        case .warning: Dusk.warning
        case .error, .fault: Dusk.red
        }
    }
}

extension LogCategory {
    var title: String {
        switch self {
        case .app: uiString("category_app", table: .logs)
        case .engine: uiString("category_engine", table: .logs)
        case .turn: uiString("category_turn", table: .logs)
        case .store: uiString("category_store", table: .logs)
        case .shell: uiString("category_shell", table: .logs)
        case .crash: uiString("category_crash", table: .logs)
        }
    }
}
