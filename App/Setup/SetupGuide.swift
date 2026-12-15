// Whether the first-run setup is due, and the facts its pages read from iOS. The setup is
// offered once per `SetupStep.version` to a user with no provider; "Run setup again" in
// Settings opens it at any time.
import AVFoundation
import DuskCore
import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class SetupGuide {
    static let shared = SetupGuide()
    private static let key = "setup.completed"

    /// The setup version last finished or skipped; 0 before the first.
    private(set) var completed: Int
    /// The first-run setup is on screen.
    var presented = false

    private init() {
        completed = UserDefaults.standard.integer(forKey: Self.key)
    }

    /// Look at a fresh snapshot once the database is open: offer the setup, or mark it seen
    /// for a user who is already connected (an update from a version without it).
    func consider(_ s: Snapshot?) {
        guard let s, completed < SetupStep.version, !presented else { return }
        if SetupStep.offered(completed: completed, connected: !s.settings.profiles.isEmpty) {
            presented = true
        } else {
            finish()
        }
    }

    /// Finished or skipped: not offered again at this version.
    func finish() {
        UserDefaults.standard.set(SetupStep.version, forKey: Self.key)
        completed = SetupStep.version
        presented = false
    }
}

extension SetupFacts {
    /// What iOS and the snapshot say now. Cheap enough to call whenever the app becomes active.
    @MainActor static func read(_ s: Snapshot?) async -> SetupFacts {
        var facts = SetupFacts()
        facts.apply(s)
        let notifications = await withCheckedContinuation { done in
            UNUserNotificationCenter.current().getNotificationSettings { done.resume(returning: $0.authorizationStatus) }
        }
        facts.notifications = switch notifications {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
        facts.hasCamera = AVCaptureDevice.default(for: .video) != nil
        facts.camera = cameraPermission()
        facts.background = UIApplication.shared.backgroundRefreshStatus == .available ? .allowed : .denied
        facts.aShell = AShellFacts.read()
        return facts
    }

    /// The facts that come from the snapshot rather than iOS; they change without the app
    /// leaving the screen.
    mutating func apply(_ s: Snapshot?) {
        connected = s?.remote == true
        toolsEnabled = s?.settings.terminalTool == true
        wantsAShell = s?.settings.termux == true
    }

    static func cameraPermission() -> Permission {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: .notAsked
        case .authorized: .allowed
        default: .denied
        }
    }
}

extension AShellFacts {
    /// Which apps are installed (`LSApplicationQueriesSchemes`) and the last probe's verdict.
    @MainActor static func read() -> AShellFacts {
        let installed = { (address: String) in URL(string: address).map(UIApplication.shared.canOpenURL) ?? false }
        return AShellFacts(installed: installed("ashell:"), shortcutsInstalled: installed("shortcuts://"),
                           verdict: AShellProbe.last)
    }
}
