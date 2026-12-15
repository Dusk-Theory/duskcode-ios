// The Artifacts sheet: what the chat made or received, from its session folder and its
// project, as a grid filtered by kind. A tap previews (QuickLook, or the HTML preview with
// scripts off); the context menu shares, shows the file in Files or deletes it after asking.
import DuskCore
import QuickLook
import SwiftUI

struct ArtifactsPage: View {
    let s: Snapshot
    let vm: ChatViewModel

    @State private var list: ArtifactList?
    @State private var filter: Artifact.Kind?
    @State private var preview: URL?
    @State private var web: Artifact?
    @State private var deleting: Artifact?
    @Environment(\.openURL) private var openURL

    private var shown: [Artifact] { (list?.items ?? []).filter { filter == nil || $0.kind == filter } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let list {
                if list.items.isEmpty {
                    Hint(uiString("no_artifacts", table: .artifacts))
                } else {
                    filters(list)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 10)], spacing: 12) {
                        ForEach(shown) { artifact in
                            Button { open(artifact) } label: { ArtifactTile(artifact: artifact) }
                                .buttonStyle(.plain)
                                .contextMenu { menu(artifact) }
                        }
                    }
                    if list.truncated { Hint(uiString("artifacts_truncated", table: .artifacts, ArtifactIndex.maxFiles)) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            }
        }
        .task(id: s.active) { await load() }
        .quickLookPreview($preview, in: shown.filter { $0.kind != .web }.map(\.url))
        .sheet(item: $web) { artifact in HTMLPreview(artifact: artifact) }
        .confirmationDialog(uiString("delete_artifact", table: .artifacts),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { artifact in
            Button(uiString("delete", table: .common), role: .destructive) {
                Haptics.play(.destructive)
                delete(artifact)
            }
            Button(uiString("cancel", table: .common), role: .cancel) {}
        } message: { artifact in
            Text(uiString("delete_artifact_hint", table: .artifacts, artifact.path))
        }
    }

    private func filters(_ list: ArtifactList) -> some View {
        let present = Artifact.Kind.allCases.filter { kind in list.items.contains { $0.kind == kind } }
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip(nil, count: list.items.count)
                ForEach(present, id: \.self) { kind in chip(kind, count: list.items.filter { $0.kind == kind }.count) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ kind: Artifact.Kind?, count: Int) -> some View {
        let selected = filter == kind
        return Button {
            if filter != kind { Haptics.play(.select) }
            filter = kind
        } label: {
            Text("\(Self.title(kind)) \(count)")
                .font(Dusk.text(14, selected ? .semibold : .regular))
                .foregroundStyle(selected ? Dusk.onAccent : Dusk.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(selected ? Dusk.amber : Dusk.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func title(_ kind: Artifact.Kind?) -> String {
        switch kind {
        case nil: uiString("kind_all", table: .artifacts)
        case .image: uiString("kind_image", table: .artifacts)
        case .document: uiString("kind_document", table: .artifacts)
        case .code: uiString("kind_code", table: .artifacts)
        case .web: uiString("kind_web", table: .artifacts)
        case .archive: uiString("kind_archive", table: .artifacts)
        case .media: uiString("kind_media", table: .artifacts)
        case .other: uiString("kind_other", table: .artifacts)
        }
    }

    @ViewBuilder private func menu(_ artifact: Artifact) -> some View {
        Button { open(artifact) } label: { Label(uiString("open_artifact", table: .artifacts), systemImage: "eye") }
        ShareLink(item: artifact.url) { Label(uiString("share", table: .artifacts), systemImage: "square.and.arrow.up") }
        if let files = filesURL(artifact) {
            Button { openURL(files) } label: { Label(uiString("show_in_files", table: .artifacts), systemImage: "folder") }
        }
        Divider()
        Button(role: .destructive) { deleting = artifact } label: {
            Label(uiString("delete", table: .common), systemImage: "trash")
        }
    }

    private func open(_ artifact: Artifact) {
        if artifact.kind == .web { web = artifact } else { preview = artifact.url }
    }

    private func load() async {
        list = (try? await vm.artifacts(chat: s.active)) ?? ArtifactList()
    }

    private func delete(_ artifact: Artifact) {
        Task {
            if await vm.deleteArtifact(artifact, chat: s.active) { await load() }
        }
    }

    /// The file's folder in the Files app; files outside the shared workspace (a temporary
    /// chat's) have none.
    private func filesURL(_ artifact: Artifact) -> URL? {
        let workspace = IOSSystemShell.workspace.standardizedFileURL.path(percentEncoded: false)
        let parent = artifact.url.deletingLastPathComponent().standardizedFileURL
        guard parent.path(percentEncoded: false).hasPrefix(workspace) else { return nil }
        return URL(string: "shareddocuments://" + parent.path(percentEncoded: true))
    }
}

/// One file in the grid: a thumbnail or an icon, its name, size and where it lies.
struct ArtifactTile: View {
    let artifact: Artifact

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if artifact.kind == .image {
                    Thumbnail(url: artifact.url, side: 104)
                } else {
                    Glyph(symbol: Self.symbol(artifact.kind), size: 34, color: Dusk.secondary)
                        .frame(width: 104, height: 104)
                        .background(Dusk.raised, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(artifact.name)
                .font(Dusk.text(13))
                .foregroundStyle(Dusk.ink)
                .lineLimit(2)
            Text(ByteCountFormatter.string(fromByteCount: artifact.bytes, countStyle: .file)
                 + (artifact.root == .project ? " · " + uiString("in_project", table: .artifacts) : ""))
                .font(Dusk.text(11))
                .foregroundStyle(Dusk.muted)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(artifact.path)
    }

    static func symbol(_ kind: Artifact.Kind) -> String {
        switch kind {
        case .image: "photo"
        case .document: "doc.text"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .web: "globe"
        case .archive: "archivebox"
        case .media: "play.rectangle"
        case .other: "doc"
        }
    }
}
