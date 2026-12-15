// Projects: list, attach, create or edit (name, path, environment, instructions) and forget
// projects. Creating prepares the folder with `vm.console.prepare(root:termux:)` before
// `.saveProject`.
import DuskCore
import DuskShell
import SwiftUI

/// Where a project folder lives, as the user reads it.
private func location(_ termux: Bool) -> String {
    environmentName(termux) + " · " + workspaceFolder + "/"
}

/// What saving a new project does.
enum ProjectCreation {
    /// Attach the active chat to it.
    case attach
    /// Start a new chat in it (`Request.createProject`).
    case newChat
}

struct Projects: View {
    let s: Snapshot
    let vm: ChatViewModel
    let show: (Page?) -> Void
    /// Open straight in the form of a new project.
    let creating: ProjectCreation?

    @State private var editor: Project?
    @State private var forget: Project?
    @State private var query = ""

    init(s: Snapshot, vm: ChatViewModel, show: @escaping (Page?) -> Void, creating: ProjectCreation? = nil) {
        self.s = s
        self.vm = vm
        self.show = show
        self.creating = creating
        _editor = State(initialValue: creating.map { _ in Project(id: 0, name: "", path: "", termux: s.settings.termux, note: "") })
    }

    var body: some View {
        // Only the chat whose turn runs keeps its project; the core refuses the rest too.
        let busy = s.generating == s.active || vm.console.busy
        VStack(alignment: .leading, spacing: 0) {
            if busy { Hint(uiString("projects_busy", table: .projects)) }
            if let project = editor {
                ProjectEditor(project: project, newChat: creating == .newChat, busy: busy && creating != .newChat,
                              s: s, vm: vm, apply: apply,
                              cancel: { if creating == nil { editor = nil } else { show(nil) } }, forget: { forget = project })
                    .id(project.id)
            } else {
                Hint(uiString("project_scope", table: .projects))
                SheetOption(icon: "plus", title: uiString("add_project", table: .projects), color: Dusk.amber) {
                    if !busy { editor = Project(id: 0, name: "", path: "", termux: s.settings.termux, note: "") }
                }
                .accessibilityIdentifier("addProject")
                SheetOption(icon: "terminal_window", title: uiString("no_project", table: .projects), selected: s.project == nil) {
                    if !busy { apply(.attach(chat: s.active, project: nil)) }
                }
                if s.projects.count > 6 {
                    SheetField(label: uiString("find_project", table: .projects), value: $query)
                }
                let found = s.projects.filter {
                    query.isBlank || $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query)
                }
                ForEach(found) { project in
                    HStack(spacing: 0) {
                        SheetOption(icon: "folder", title: project.name, selected: s.project?.id == project.id,
                                    hint: location(project.termux) + project.path) {
                            if !busy { apply(.attach(chat: s.active, project: project.id)) }
                        }
                        ActionButton("pencil", label: uiString("edit_project", table: .projects), tint: Dusk.secondary) { editor = project }
                    }
                }
                SheetRule()
                SheetOption(icon: "diff", title: uiString("changes", table: .activity)) { show(.changes) }
                SheetOption(icon: "terminal_window", title: uiString("terminal", table: .common)) { show(.terminal) }
            }
        }
        .alert(uiString("forget_project", table: .projects), isPresented: Binding(get: { forget != nil }, set: { if !$0 { forget = nil } }),
               presenting: forget) { project in
            Button(uiString("cancel", table: .common), role: .cancel) {}
            Button(uiString("forget_project", table: .projects), role: .destructive) { apply(.forgetProject(id: project.id)) }
        } message: { project in
            Text(uiString("forget_hint", table: .projects, project.name))
        }
    }

    private func apply(_ request: Request) {
        vm.execute(request) { show(nil) }
    }
}

/// The form of a new (`id == 0`) or existing project. Only a new project chooses its
/// environment and folder; the folder is a relative path of plain names, entered without
/// following symlinks (`validPath`, `enterProject`).
private struct ProjectEditor: View {
    let project: Project
    /// Saving a new project starts a new chat in it instead of attaching the active chat.
    let newChat: Bool
    let busy: Bool
    let s: Snapshot
    let vm: ChatViewModel
    let apply: (Request) -> Void
    let cancel: () -> Void
    let forget: () -> Void

    @State private var name: String
    @State private var path: String
    @State private var termux: Bool
    @State private var note: String
    @State private var checking = false
    @State private var failure: String?

    init(project: Project, newChat: Bool, busy: Bool, s: Snapshot, vm: ChatViewModel, apply: @escaping (Request) -> Void,
         cancel: @escaping () -> Void, forget: @escaping () -> Void) {
        self.project = project
        self.newChat = newChat
        self.busy = busy
        self.s = s
        self.vm = vm
        self.apply = apply
        self.cancel = cancel
        self.forget = forget
        _name = State(initialValue: project.name)
        _path = State(initialValue: project.path)
        _termux = State(initialValue: project.termux)
        _note = State(initialValue: project.note)
    }

    var body: some View {
        let fresh = project.id == 0
        let folder = path.trimmingCharacters(in: .whitespacesAndNewlines)
        SheetField(label: uiString("project_name", table: .projects), value: Binding(get: { name }, set: { name = String($0.prefix(80)) }),
                   autofocus: fresh)
        if fresh {
            SheetToggle(title: uiString("project_termux", table: .projects), enabled: $termux)
            Hint(location(termux))
            SheetField(label: uiString("project_path", table: .projects), value: Binding(get: { path }, set: { path = String($0.prefix(300)) }),
                       code: true, placeholder: "logbrief-01")
            Hint(uiString("project_path_hint", table: .projects))
        } else {
            Text(location(termux) + path)
                .font(Dusk.text(16))
                .foregroundStyle(Dusk.mint)
                .textSelection(.enabled)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
        }
        SheetField(label: uiString("project_instructions", table: .projects),
                   value: Binding(get: { note }, set: { note = String($0.prefix(Limits.noteCharacters)) }), multiline: true)
        Hint(uiString("instructions_hint", table: .projects))
        if let failure {
            Text(diagnostic(failure)).font(Dusk.text(15)).foregroundStyle(Dusk.red).padding(.horizontal, 6)
        }
        SaveButton(enabled: !busy && !checking && !name.isBlank && validPath(folder) && !ChatFolders.reserves(folder)) {
            checking = true
            failure = nil
            Task {
                do {
                    if fresh { try await vm.console.prepare(root: folder, termux: termux) }
                    let saved = Project(id: project.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                        path: folder, termux: termux, note: note)
                    apply(fresh && newChat ? .createProject(project: saved) : .saveProject(chat: s.active, project: saved))
                } catch is CancellationError {
                } catch let error as DuskError {
                    failure = error.code
                } catch let error as any LocalizedError {
                    failure = error.errorDescription ?? uiString("project_unavailable", table: .diagnostics)
                } catch {
                    failure = uiString("project_unavailable", table: .diagnostics)
                }
                checking = false
            }
        }
        HStack {
            SheetLink(uiString("cancel", table: .common), action: cancel).disabled(checking)
            Spacer()
            if !fresh {
                SheetLink(uiString("forget_project", table: .projects), color: Dusk.red, action: forget).disabled(busy)
            }
        }
    }
}
