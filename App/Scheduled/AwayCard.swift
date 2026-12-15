// "While you were away": the scheduled tasks that came due while the app was closed, how
// often, and whether their catch-up run started. Only the tasks' own titles show.
import DuskCore
import SwiftUI

struct AwayCard: View {
    let s: Snapshot
    let vm: ChatViewModel

    var body: some View {
        if let away = s.away {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Glyph("clock", size: 16, color: Dusk.iris)
                    Text(uiString("away_title", table: .scheduled))
                        .font(Dusk.text(13, .semibold))
                        .foregroundStyle(Dusk.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ActionButton("x", label: uiString("close", table: .common), tint: Dusk.muted) {
                        vm.execute(.dismissAway)
                    }
                }
                ForEach(away.suffix(3)) { run in row(run) }
                if away.count > 3 {
                    Text(uiString("away_more", table: .scheduled, away.count - 3))
                        .font(Dusk.text(12))
                        .foregroundStyle(Dusk.muted)
                }
            }
            .padding(.leading, 14)
            .padding(.vertical, 6)
            .background(Dusk.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Dusk.line))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            .accessibilityElement(children: .contain)
        }
    }

    private func row(_ run: AwayRun) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ScheduleWords.title(run.title))
                    .font(Dusk.text(13, .medium))
                    .foregroundStyle(Dusk.ink)
                    .lineLimit(1)
                Text(detail(run))
                    .font(Dusk.text(12))
                    .foregroundStyle(run.error == nil ? Dusk.secondary : Dusk.red)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let chat = run.chat, s.chats.contains(where: { $0.id == chat }), chat != s.active {
                SheetLink(uiString("away_open", table: .scheduled)) { vm.execute(.select(id: chat)) }
            }
        }
    }

    private func detail(_ run: AwayRun) -> String {
        let due = run.missed > 1
            ? uiString("away_due_times", table: .scheduled, ScheduleWords.moment(run.due), run.missed)
            : uiString("away_due", table: .scheduled, ScheduleWords.moment(run.due))
        let outcome = run.error.map { uiString("away_failed", table: .scheduled, diagnostic($0)) }
            ?? uiString("away_started", table: .scheduled)
        return due + " · " + outcome
    }
}
