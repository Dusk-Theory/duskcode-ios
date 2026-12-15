import DuskCore

// SwiftUI declares its own `Settings` (the macOS settings scene). Inside the app the name
// always means the core settings record.
typealias Settings = DuskCore.Settings

/// The sheets of the app (Kotlin: `Page` in Workspace.kt). `Workspace` presents one at a
/// time and `Sheet` draws its content.
enum Page: String, Identifiable, CaseIterable {
    case model, effort, context, settings, provider, chat, rename, delete, prompts, terminal
    case permissions, navigator, projects, changes

    var id: String { rawValue }

    /// The sheet keeps typed input in local state until its Save button: closing it
    /// from outside would drop that input.
    var holdsInput: Bool {
        switch self {
        case .settings, .provider, .rename, .projects, .context: true
        default: false
        }
    }
}
