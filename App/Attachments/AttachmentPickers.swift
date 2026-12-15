// Where the + menu's files come from: the camera, the photo library (PhotosPicker, which
// needs no library permission), the Files app and the pasteboard. Each hands the bytes to
// `vm.attach`; the core prepares and stores them. Without camera access the app explains
// and offers Settings instead of failing.
import AVFoundation
import DuskCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Present the picker for `source` when it is set, and reset it when done.
    func attachmentPickers(_ source: Binding<AttachmentSource?>, vm: ChatViewModel) -> some View {
        modifier(AttachmentPickers(source: source, vm: vm))
    }
}

private struct AttachmentPickers: ViewModifier {
    @Binding var source: AttachmentSource?
    let vm: ChatViewModel

    @State private var photos = false
    @State private var files = false
    @State private var camera = false
    @State private var cameraDenied = false
    @State private var picked: [PhotosPickerItem] = []
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .onChange(of: source) { _, next in
                guard let next else { return }
                source = nil
                switch next {
                case .photos: photos = true
                case .files: files = true
                case .camera: openCamera()
                }
            }
            .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: Attachment.perMessage,
                          matching: .images, preferredItemEncoding: .compatible)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                for item in items { load(item) }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case let .success(urls) = result else { return }
                for url in urls.prefix(Attachment.perMessage) { read(url) }
            }
            .fullScreenCover(isPresented: $camera) {
                CameraPicker { data in
                    camera = false
                    if let data { vm.attach(data, name: "Camera.jpg", type: UTType.jpeg.identifier) }
                }
                .ignoresSafeArea()
            }
            .alert(uiString("camera_denied", table: .composer), isPresented: $cameraDenied) {
                Button(uiString("open_settings", table: .composer)) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button(uiString("close", table: .common), role: .cancel) {}
            } message: {
                Text(uiString("camera_denied_hint", table: .composer))
            }
    }

    /// The camera, after asking for access the first time; an explanation when it is off.
    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            camera = true
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if granted { camera = true } else { cameraDenied = true }
            }
        default:
            cameraDenied = true
        }
    }

    private func load(_ item: PhotosPickerItem) {
        let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                vm.error = DuskError.unreadableImage.code
                return
            }
            vm.attach(data, name: "Photo." + (type?.preferredFilenameExtension ?? "jpg"), type: type?.identifier)
        }
    }

    /// A file from the Files app, read off the main thread after a size check.
    private func read(_ url: URL) {
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> (Data, String?)? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isRegularFileKey])
                guard values?.isRegularFile == true, (values?.fileSize ?? .max) <= ImagePreparer.maxInputBytes,
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return (data, values?.contentType?.identifier)
            }.value
            guard let (data, type) = read else {
                vm.error = DuskError.fileTooLarge.code
                return
            }
            vm.attach(data, name: url.lastPathComponent, type: type)
        }
    }
}

/// A picture on the pasteboard, as data with its type: the first item's own bytes when it
/// has an image type, else the rendered image as PNG.
@MainActor
enum PastedImage {
    static var available: Bool { UIPasteboard.general.hasImages }

    static func take() -> (data: Data, type: String)? {
        let board = UIPasteboard.general
        for type in [UTType.png, .jpeg, .heic, .gif, .tiff, .image] {
            if let data = board.data(forPasteboardType: type.identifier) { return (data, type.identifier) }
        }
        return board.image?.pngData().map { ($0, UTType.png.identifier) }
    }
}
