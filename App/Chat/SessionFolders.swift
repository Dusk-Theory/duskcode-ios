// Where the app's chats keep their files (`ChatFolders`): saved chats in the shell's
// workspace, temporary chats in tmp/dusk-temp with complete data protection.
import DuskCore
import Foundation

extension ChatFolders {
    /// The app's folders. Temporary folders are readable only while the device is unlocked
    /// and never backed up. Full access reaches the whole container.
    static let app = ChatFolders(
        workspace: IOSSystemShell.workspace,
        temporary: URL.temporaryDirectory.appending(path: "dusk-temp", directoryHint: .isDirectory),
        sandbox: URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory),
        protect: { folder in
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                  ofItemAtPath: folder.path(percentEncoded: false))
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = folder
            try folder.setResourceValues(values)
        })

    /// A saved chat's folder for the Files app.
    static func filesURL(_ folder: String) -> URL? {
        let path = IOSSystemShell.workspace.appending(path: folder, directoryHint: .isDirectory).path(percentEncoded: true)
        return URL(string: "shareddocuments://" + path)
    }
}
