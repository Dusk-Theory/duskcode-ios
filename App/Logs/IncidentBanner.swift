// The banner over the chat column (under the history drawer) after a crash, or once a shell
// command could not be stopped: what happened, the way to the log, and Dismiss.
import SwiftUI

struct IncidentBanner: View {
    let watch: CrashWatch

    @State private var logs = false

    var body: some View {
        if let notice = watch.notice {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.title(notice))
                        .font(Dusk.text(15, .semibold))
                        .foregroundStyle(Dusk.ink)
                    Text(uiString(notice == .shellStopped ? "shell_stopped_hint" : "banner_hint", table: .logs))
                        .font(Dusk.text(13))
                        .foregroundStyle(Dusk.secondary)
                    HStack(spacing: 16) {
                        Button(uiString("open_logs", table: .logs)) {
                            Haptics.play(.tap)
                            logs = true
                        }
                            .foregroundStyle(Dusk.amber)
                        Button(uiString("dismiss", table: .logs)) {
                            Haptics.play(.tap)
                            watch.dismiss()
                        }
                            .foregroundStyle(Dusk.muted)
                    }
                    .font(Dusk.text(14, .medium))
                    .buttonStyle(.pressable())
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Dusk.raised, in: .rounded(.medium))
            .overlay(RoundedRectangle.rounded(.medium).strokeBorder(Dusk.warning.opacity(0.5), lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .entrance(.rise)
            .onAppear { Haptics.play(.error) }
            .sheet(isPresented: $logs) {
                LogsSheet { logs = false }
            }
        }
    }

    private static func title(_ notice: CrashWatch.Notice) -> String {
        switch notice {
        case .crashed: uiString("unclean_exit", table: .logs)
        case .crash: uiString("crash_reported", table: .logs)
        case .shellStopped: uiString("shell_stopped", table: .logs)
        }
    }
}
