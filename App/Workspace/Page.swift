/// The sheets of the app. `Workspace` presents one at a time and `Sheet` draws its content.
enum Page: String, Identifiable, CaseIterable {
    case model, effort, context, settings, provider, chat, rename, delete, prompts, terminal
    case permissions, navigator, projects, changes, tasks
    /// The files of the chat's folder and project.
    case artifacts
    /// A new project for the active chat (the ⋯ menu).
    case addProject
    /// A new project with a new chat in it (the history drawer).
    case newProject
    /// Scheduled tasks: the list and the editor.
    case scheduled

    var id: String { rawValue }

    /// The sheet keeps typed input in local state until its Save button: closing it
    /// from outside would drop that input.
    var holdsInput: Bool {
        switch self {
        case .settings, .provider, .rename, .projects, .context, .addProject, .newProject, .scheduled: true
        default: false
        }
    }
}
