// The agent's task board (the `tasks` tool): a one-line card above the composer and the
// Tasks sheet with every task, its steps and how long each took.
import DuskCore
import SwiftUI

/// The running step and the count of done steps; opens the Tasks sheet. Hidden when the
/// board is empty or every task is done.
struct TaskBoardCard: View {
    let tasks: [AgentTask]
    let open: () -> Void

    var body: some View {
        let steps = tasks.flatMap(\.items)
        if tasks.contains(where: { !$0.done }) {
            Button {
                Haptics.play(.tap)
                open()
            } label: {
                HStack(spacing: 8) {
                    Glyph("list", size: 16, color: Dusk.iris)
                    Text(current.map(\.text) ?? tasks.first { !$0.done }?.text ?? "")
                        .font(Dusk.text(13, .medium))
                        .foregroundStyle(Dusk.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !steps.isEmpty {
                        Text(uiString("tasks_progress", table: .activity, steps.filter(\.done).count, steps.count))
                            .font(Dusk.mono(12))
                            .foregroundStyle(Dusk.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Dusk.surface, in: .rounded(.medium))
                .overlay(RoundedRectangle.rounded(.medium).stroke(Dusk.line))
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(.row))
            .entrance(.rise)
            .duskHover()
            .accessibilityLabel(uiString("tasks", table: .activity))
        }
    }

    private var current: TaskItem? { tasks.lazy.flatMap(\.items).first(where: \.running) }
}

/// Every task with its steps: done, running (with a live timer) or waiting.
struct TasksPage: View {
    let tasks: [AgentTask]

    var body: some View {
        if tasks.isEmpty {
            Text(uiString("tasks_empty", table: .activity))
                .font(Dusk.text(14))
                .foregroundStyle(Dusk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
        } else {
            ScrollView {
                TaskList(tasks: tasks).padding(18)
            }
        }
    }
}

/// The tasks one under another, their steps indented under them; the Tasks sheet and the
/// side panel's Todo.
struct TaskList: View {
    let tasks: [AgentTask]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(tasks) { task in
                VStack(alignment: .leading, spacing: 6) {
                    row(mark: task.done ? .done : .waiting, text: task.text, bold: true)
                    ForEach(task.items) { item in
                        step(item).padding(.leading, 24)
                    }
                }
            }
        }
    }

    private enum Mark { case done, running, waiting }

    private func step(_ item: TaskItem) -> some View {
        TimelineView(.periodic(from: .now, by: item.running ? 1 : 3600)) { context in
            let now = Int64(context.date.timeIntervalSince1970 * 1000)
            row(mark: item.done ? .done : item.running ? .running : .waiting, text: item.text, bold: false,
                time: item.started.map { duration(max(0, (item.finished ?? now) - $0)) })
        }
    }

    private func row(mark: Mark, text: String, bold: Bool, time: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            switch mark {
            case .done: Glyph("check", size: 15, color: Dusk.mint)
            case .running: Glyph("play", size: 15, color: Dusk.amber)
            case .waiting: Circle().stroke(Dusk.muted, lineWidth: 1.5).frame(width: 13, height: 13)
            }
            Text(text)
                .font(Dusk.text(bold ? 15 : 14, bold ? .semibold : .regular))
                .foregroundStyle(mark == .done ? Dusk.secondary : Dusk.ink)
                .strikethrough(mark == .done && !bold, color: Dusk.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let time {
                Text(time).font(Dusk.mono(12)).foregroundStyle(Dusk.iris)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
