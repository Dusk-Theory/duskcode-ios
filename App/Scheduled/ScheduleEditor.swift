// The form of one scheduled task: title, prompt, project, chat, repeat and whether it is
// on. The core checks the draft and works out the next run; the form only previews it.
import DuskCore
import SwiftUI
import UserNotifications

struct ScheduleEditor: View {
    let s: Snapshot
    let vm: ChatViewModel
    /// The task being changed; nil makes a new one.
    let original: Schedule?
    let done: () -> Void

    @State private var title: String
    @State private var prompt: String
    @State private var project: Int64?
    @State private var chat: Int64?
    @State private var kind: RepeatKind
    @State private var time: Date
    @State private var once: Date
    @State private var interval: Int
    @State private var weekday: Int
    @State private var days: Int
    @State private var enabled: Bool
    @State private var deleting = false

    init(s: Snapshot, vm: ChatViewModel, original: Schedule?, done: @escaping () -> Void) {
        self.s = s
        self.vm = vm
        self.original = original
        self.done = done
        let calendar = Calendar.autoupdatingCurrent
        let repeats = original?.repeats ?? .daily(at: Clock(hour: 9, minute: 0))
        let clock = repeats.daysAndTime?.at ?? Clock(hour: 9, minute: 0)
        _title = State(initialValue: original?.title ?? "")
        _prompt = State(initialValue: original?.prompt ?? "")
        _project = State(initialValue: original?.project ?? s.project?.id ?? s.projects.first?.id)
        _chat = State(initialValue: original?.chat)
        _kind = State(initialValue: RepeatKind(repeats))
        _time = State(initialValue: calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: Date()) ?? Date())
        if case let .once(at) = repeats {
            _once = State(initialValue: Date(milliseconds: at))
        } else {
            _once = State(initialValue: Date().addingTimeInterval(3600))
        }
        if case let .interval(minutes) = repeats {
            _interval = State(initialValue: minutes)
        } else {
            _interval = State(initialValue: 60)
        }
        if case let .weekly(day, _) = repeats {
            _weekday = State(initialValue: day)
        } else {
            _weekday = State(initialValue: (calendar.component(.weekday, from: Date()) + 5) % 7)
        }
        if case let .custom(bits, _) = repeats {
            _days = State(initialValue: bits)
        } else {
            _days = State(initialValue: Repeat.weekdayBits)
        }
        _enabled = State(initialValue: original?.enabled ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetField(label: uiString("schedule_title", table: .scheduled), value: $title,
                       placeholder: uiString("untitled_task", table: .scheduled))
            SheetField(label: uiString("schedule_prompt", table: .scheduled), value: $prompt, multiline: true)
            choices
            SheetToggle(title: uiString("schedule_enabled", table: .scheduled), enabled: $enabled)
            Hint(preview)
            SaveButton(enabled: project != nil && !prompt.isBlank, action: save)
            HStack {
                SheetLink(uiString("cancel", table: .common), action: done)
                Spacer()
                if original != nil {
                    SheetLink(uiString("delete_schedule", table: .scheduled), color: Dusk.red) { deleting = true }
                }
            }
            .padding(.top, 8)
        }
        .alert(uiString("delete_schedule_question", table: .scheduled), isPresented: $deleting) {
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("delete", table: .common), role: .destructive) {
                if let id = original?.id { vm.execute(.deleteSchedule(id: id), success: done) }
            }
        }
    }

    // MARK: Choices

    @ViewBuilder private var choices: some View {
        row(uiString("schedule_project", table: .scheduled)) {
            Picker("", selection: $project) {
                ForEach(s.projects) { Text($0.name).tag(Int64?.some($0.id)) }
            }
        }
        .onChange(of: project) { chat = nil }
        row(uiString("schedule_chat", table: .scheduled)) {
            Picker("", selection: $chat) {
                Text(uiString("schedule_new_chat", table: .scheduled)).tag(Int64?.none)
                ForEach(chats) { chat in
                    Text(chat.title.isEmpty ? uiString("untitled_chat", table: .scheduled) : chat.title).tag(Int64?.some(chat.id))
                }
            }
        }
        row(uiString("schedule_repeat", table: .scheduled)) {
            Picker("", selection: $kind) {
                ForEach(RepeatKind.allCases) { Text($0.title).tag($0) }
            }
        }
        switch kind {
        case .once:
            row(uiString("schedule_date", table: .scheduled)) {
                DatePicker("", selection: $once, in: Date()..., displayedComponents: [.date, .hourAndMinute])
            }
        case .interval:
            row(uiString("schedule_every", table: .scheduled)) {
                Picker("", selection: $interval) {
                    ForEach(ScheduleWords.intervals, id: \.self) { Text(ScheduleWords.interval($0)).tag($0) }
                }
            }
        case .weekly:
            row(uiString("schedule_day", table: .scheduled)) {
                Picker("", selection: $weekday) {
                    ForEach(Array(ScheduleWords.dayNames.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }
            }
            timeRow
        case .custom:
            dayToggles
            timeRow
        case .daily, .weekdays, .weekends:
            timeRow
        }
    }

    private var timeRow: some View {
        row(uiString("schedule_time", table: .scheduled)) {
            DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
        }
    }

    private var dayToggles: some View {
        HStack(spacing: 4) {
            ForEach(Array(ScheduleWords.dayNames.enumerated()), id: \.offset) { index, name in
                let on = days & (1 << index) != 0
                Button { days ^= 1 << index } label: {
                    Text(name)
                        .font(Dusk.text(13))
                        .foregroundStyle(on ? Dusk.panel : Dusk.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? Dusk.amber : Dusk.panel, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(label).font(Dusk.text(15)).foregroundStyle(Dusk.ink)
            Spacer()
            control().labelsHidden().tint(Dusk.amber)
        }
        .padding(6)
        .frame(minHeight: 44)
    }

    /// Saved chats of the chosen project: a run may continue one of them.
    private var chats: [Chat] {
        s.chats.filter { $0.id > 0 && $0.project != nil && $0.project == project }
    }

    // MARK: Draft

    private var repeats: Repeat {
        let parts = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: time)
        let clock = Clock(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
        switch kind {
        case .once: return .once(at: once.milliseconds)
        case .interval: return .interval(minutes: interval)
        case .daily: return .daily(at: clock)
        case .weekdays: return .weekdays(at: clock)
        case .weekends: return .weekends(at: clock)
        case .weekly: return .weekly(day: weekday, at: clock)
        case .custom: return .custom(days: days, at: clock)
        }
    }

    /// When the first reminder would come, as the timetable works it out, and the promise
    /// the app can keep: a reminder, not an exact unattended start.
    private var preview: String {
        let next = enabled ? Timetable.next(repeats, after: Date(), calendar: .autoupdatingCurrent) : nil
        let when = next.map { uiString("next_reminder", table: .scheduled, ScheduleWords.moment($0.milliseconds)) }
            ?? uiString("no_next", table: .scheduled)
        return when + "\n" + uiString("reminder_promise", table: .scheduled)
    }

    private func save() {
        guard let project else { return }
        let draft = ScheduleDraft(id: original?.id, project: project, chat: chat, title: title, prompt: prompt,
                                  repeats: repeats, enabled: enabled)
        // Reminders are the whole point: ask once, when the first task is saved.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        vm.execute(.saveSchedule(draft: draft), success: done)
    }
}
