// Device integrity (JAIL-1, decisions D1 and D17): the App Store build only warns that the
// device looks modified (jailbroken). It unlocks nothing, blocks nothing and sends nothing
// anywhere; there is no off-store build. Any of these heuristics can be fooled either way,
// so the result is shown as a hint, never used as a security decision:
//
// 1. Files a jailbreak leaves (package managers, bootstrap folders, substrate, sshd). The
//    sandbox hides them on a stock device.
// 2. A write outside the container succeeds (a stock sandbox refuses it).
// 3. A loaded library with the name of a hooking framework (dyld image list).
//
// No jailbreak URL schemes are queried: the plan keeps them out of the App Store build's
// LSApplicationQueriesSchemes.
import Foundation
import MachO

enum IntegrityCheck {
    /// One heuristic that fired.
    enum Signal: String, CaseIterable, Sendable {
        case files
        case writableSystem
        case injectedLibraries
    }

    /// Container signs are separate from device integrity. Never infer host privileges.
    enum Container: Sendable, Equatable { case nyxian, packageRoot }

    static let container: Container? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        let paths = (0..<_dyld_image_count()).compactMap { index in
            _dyld_get_image_name(index).map { String(cString: $0) }
        }
        return detectContainer(images: paths, home: NSHomeDirectory(), exists: FileManager.default.fileExists(atPath:))
        #endif
    }()

    static func detectContainer(images: [String], home: String, exists: (String) -> Bool) -> Container? {
        if images.contains(where: {
            $0.hasSuffix("/LiveProcessLegacy.framework/LiveProcessLegacy") || $0.hasSuffix("/boot/rtpatch")
        }) { return .nyxian }
        // Check a coherent package root rather than mistaking a single bundled command for one.
        for root in ["", home + "/procursus", home + "/Library/Procursus", home + "/Documents/Procursus"] {
            if exists(root + "/usr/bin/apt") && exists(root + "/usr/bin/dpkg") &&
                exists(root + "/var/lib/dpkg/status") { return .packageRoot }
        }
        return nil
    }

    /// The heuristics that fired, read once per launch (off the main thread on first use).
    static let signals: [Signal] = evaluate()

    static let files = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib", "/usr/lib/TweakInject",
        "/var/jb", "/var/binpack", "/private/var/lib/apt", "/etc/apt", "/usr/sbin/sshd",
        "/.bootstrapped", "/.installed_dopamine", "/.installed_palera1n",
    ]

    static let libraries = [
        "MobileSubstrate", "SubstrateLoader", "substitute", "libhooker", "TweakInject",
        "ellekit", "FridaGadget", "frida-agent", "cynject", "libcycript",
    ]

    private static func evaluate() -> [Signal] {
        #if targetEnvironment(simulator)
        // The simulator sees the Mac's file system and is no device.
        return []
        #else
        var found: [Signal] = []
        if files.contains(where: { FileManager.default.fileExists(atPath: $0) }) { found.append(.files) }
        if systemWritable() { found.append(.writableSystem) }
        if injected() { found.append(.injectedLibraries) }
        return found
        #endif
    }

    private static func systemWritable() -> Bool {
        let path = "/private/duskcode-integrity-\(UUID().uuidString)"
        guard (try? "".write(toFile: path, atomically: false, encoding: .utf8)) != nil else { return false }
        try? FileManager.default.removeItem(atPath: path)
        return true
    }

    private static func injected() -> Bool {
        let wanted = libraries.map { $0.lowercased() }
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            let path = String(cString: name).lowercased()
            if wanted.contains(where: path.contains) { return true }
        }
        return false
    }
}
