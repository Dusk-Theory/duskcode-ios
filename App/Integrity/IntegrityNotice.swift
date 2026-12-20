// What the user sees of `IntegrityCheck`: a banner over the app until dismissed, and a row
// in Settings › Setup. Both say that nothing is unlocked in the App Store build.
import SwiftUI

/// A dismissible banner at the top when the device looks modified; nothing otherwise.
struct IntegrityBanner: View {
    @AppStorage("integrity.dismissed") private var dismissed = false
    @State private var modified = false

    var body: some View {
        Group {
            if modified, !dismissed {
                HStack(alignment: .top, spacing: 10) {
                    Text(uiString("integrity_banner", table: .setup))
                        .font(Dusk.text(13))
                        .foregroundStyle(Dusk.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ActionButton("x", label: uiString("close", table: .common), tint: Dusk.muted) { dismissed = true }
                }
                .padding(12)
                .background(Dusk.raised, in: .rounded(.large))
                .overlay(RoundedRectangle.rounded(.large).stroke(Dusk.warning.opacity(0.6)))
                .padding(.horizontal, 12)
                .frame(maxWidth: 560)
            }
        }
        .task { modified = await IntegrityNotice.modified() }
    }
}

/// The Settings row: the state, what it means, and which heuristics fired.
struct IntegrityNotice: View {
    @State private var runtime: GuestRuntime?
    @State private var container: IntegrityCheck.Container?
    @State private var signals: [IntegrityCheck.Signal]?

    var body: some View {
        let modified = signals?.isEmpty == false
        StatusRow(title: uiString("integrity", table: .setup), state: signals == nil ? .unknown : modified ? .missing : .ok,
                  label: uiString(modified ? "integrity_modified" : "integrity_stock", table: .setup))
        .task {
            (signals, container, runtime) = await Task.detached {
                (IntegrityCheck.signals, IntegrityCheck.container, GuestRuntime.current)
            }.value
        }
        if let runtime {
            Hint(uiString(runtime.apt ? "shell_native_apt" : "shell_native", table: .setup) + " · " + runtime.path)
        } else if signals != nil {
            Hint(uiString("shell_embedded", table: .setup))
        }
        if let container {
            Hint(uiString(container == .nyxian ? "container_nyxian" : "container_packages", table: .setup))
        }
        Hint(uiString(modified ? "integrity_modified_hint" : "integrity_hint", table: .setup))
        if let signals, modified {
            ForEach(signals, id: \.self) { signal in
                Text("· " + name(signal)).font(Dusk.text(13)).foregroundStyle(Dusk.muted).padding(.horizontal, 6)
            }
        }
    }

    static func modified() async -> Bool {
        await Task.detached { !IntegrityCheck.signals.isEmpty }.value
    }

    private func name(_ signal: IntegrityCheck.Signal) -> String {
        switch signal {
        case .files: uiString("signal_files", table: .setup)
        case .writableSystem: uiString("signal_writable", table: .setup)
        case .injectedLibraries: uiString("signal_libraries", table: .setup)
        }
    }
}
