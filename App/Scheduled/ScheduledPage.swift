// The Scheduled page: every scheduled task with how it repeats and its next reminder, a way
// to run one now, and the editor. Reached from the history drawer and from Settings.
import DuskCore
import SwiftUI

struct ScheduledPage: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// Close the sheet after Run now, so the chat that runs shows; nil inside Settings.
    var close: (() -> Void)?

    /// The task in the editor; `.some(nil)` is a new one.
    @State private var editing: Schedule??

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let original = editing {
                ScheduleEditor(s: s, vm: vm, original: original) { editing = nil }
                    .id(original?.id ?? "new")
            } else {
                list
            }
        }
    }

    @ViewBuilder private var list: some View {
        Hint(uiString("scheduled_hint", table: .scheduled))
        if s.projects.isEmpty {
            Hint(uiString("schedule_project_needed", table: .scheduled))
        } else if (s.schedules?.count ?? 0) < Timetable.maxSchedules {
            SheetOption(icon: "plus", title: uiString("new_schedule", table: .scheduled), color: Dusk.amber) {
                editing = .some(nil)
            }
        }
        let schedules = s.schedules ?? []
        if schedules.isEmpty {
            Text(uiString("no_schedules", table: .scheduled))
                .font(Dusk.text(15))
                .foregroundStyle(Dusk.muted)
                .padding(12)
        }
        ForEach(schedules) { schedule in
            HStack(spacing: 0) {
                SheetOption(icon: "clock", title: ScheduleWords.title(schedule.title),
                            color: schedule.enabled ? Dusk.ink : Dusk.muted,
                            hint: ScheduleWords.summary(schedule, project: s.projects.first { $0.id == schedule.project }?.name)) {
                    editing = .some(schedule)
                }
                ActionButton("play", label: uiString("run_now", table: .scheduled), tint: Dusk.amber) { run(schedule) }
                    .disabled(s.generating != nil)
            }
        }
        SheetRule()
        Hint(uiString("scheduled_unattended_hint", table: .scheduled))
    }

    private func run(_ schedule: Schedule) {
        vm.execute(.runSchedule(id: schedule.id)) { [close] in
            close?()
            vm.openRun()
        }
    }
}
