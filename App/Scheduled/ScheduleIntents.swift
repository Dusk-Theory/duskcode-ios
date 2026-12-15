// Shortcuts and Siri: Ask Duskcode (a prompt in a new chat of a project) and Run Scheduled
// Task. Both open the app, as the engine lives in its process, and both start an unattended
// turn. Their input is untrusted, from any shortcut or automation: the project must be one
// the user saved and the prompt is capped (D23); the engine checks both again.
import AppIntents
import DuskCore
import Foundation

/// Where the intents find the app's state. Set at launch (`ScheduleTriggers.install`).
@MainActor
enum IntentBridge {
    static weak var model: ChatViewModel?

    /// The view model once the database is open; waits up to five seconds at a cold start.
    static func ready() async throws -> ChatViewModel {
        for _ in 0..<50 {
            if let model, model.state != nil { return model }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw IntentFailure(code: DuskError.notOpen.code)
    }

    static func snapshot() async throws -> Snapshot {
        guard let state = try await ready().state else { throw IntentFailure(code: DuskError.notOpen.code) }
        return state
    }
}

/// A refusal Shortcuts shows in the app's words.
struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let code: String

    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: diagnostic(code)) }
}

// MARK: Entities

struct ProjectEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("entity_project", table: "Scheduled"))
    static let defaultQuery = ProjectQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ project: Project) {
        id = String(project.id)
        name = project.name
    }
}

struct ProjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProjectEntity] {
        try await IntentBridge.snapshot().projects.filter { identifiers.contains(String($0.id)) }.map(ProjectEntity.init)
    }

    func suggestedEntities() async throws -> [ProjectEntity] {
        try await IntentBridge.snapshot().projects.map(ProjectEntity.init)
    }
}

struct ScheduleEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("entity_schedule", table: "Scheduled"))
    static let defaultQuery = ScheduleQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ schedule: Schedule) {
        id = schedule.id
        title = ScheduleWords.title(schedule.title)
    }
}

struct ScheduleQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ScheduleEntity] {
        try await (IntentBridge.snapshot().schedules ?? []).filter { identifiers.contains($0.id) }.map(ScheduleEntity.init)
    }

    func suggestedEntities() async throws -> [ScheduleEntity] {
        try await (IntentBridge.snapshot().schedules ?? []).map(ScheduleEntity.init)
    }
}

// MARK: Intents

struct AskDuskcode: AppIntent {
    static let title = LocalizedStringResource("intent_ask", table: "Scheduled")
    static let description = IntentDescription(LocalizedStringResource("intent_ask_hint", table: "Scheduled"))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("param_project", table: "Scheduled"))
    var project: ProjectEntity

    @Parameter(title: LocalizedStringResource("param_prompt", table: "Scheduled"),
               inputOptions: String.IntentInputOptions(multiline: true))
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let vm = try await IntentBridge.ready()
        guard let id = Int64(project.id), vm.state?.projects.contains(where: { $0.id == id }) == true else {
            throw IntentFailure(code: DuskError.projectRequired.code)
        }
        do {
            try Timetable.checkPrompt(prompt)
        } catch {
            throw IntentFailure(code: DuskError.invalidSchedule.code)
        }
        vm.ask(project: id, text: prompt)
        return .result()
    }
}

struct RunSchedule: AppIntent {
    static let title = LocalizedStringResource("intent_run", table: "Scheduled")
    static let description = IntentDescription(LocalizedStringResource("intent_run_hint", table: "Scheduled"))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("param_schedule", table: "Scheduled"))
    var schedule: ScheduleEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let vm = try await IntentBridge.ready()
        guard vm.state?.schedules?.contains(where: { $0.id == schedule.id }) == true else {
            throw IntentFailure(code: DuskError.stale.code)
        }
        vm.runSchedule(schedule.id)
        return .result()
    }
}

struct DuskShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskDuskcode(), phrases: ["Ask \(.applicationName)"],
                    shortTitle: LocalizedStringResource("intent_ask", table: "Scheduled"), systemImageName: "text.bubble")
        AppShortcut(intent: RunSchedule(), phrases: ["Run a scheduled task in \(.applicationName)"],
                    shortTitle: LocalizedStringResource("intent_run", table: "Scheduled"), systemImageName: "clock")
    }
}
