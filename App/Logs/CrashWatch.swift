// Catching bugs when they happen: `CrashFlag` catches this app's own crashes, the run marker
// tells that the last session ended while in front (a crash, but also a memory kill or a
// relaunch from Xcode), and MetricKit delivers the system's crash, hang and resource reports
// (on a device, usually at the next launch). All go to the log; only a real crash raises the
// banner, once. Nothing is sent anywhere (D18).
import DuskCore
import Foundation
import MetricKit
import Observation

@MainActor @Observable
final class CrashWatch {
    static let shared = CrashWatch()

    /// What the banner says, until dismissed.
    enum Notice: Equatable {
        /// The last session crashed (caught by `CrashFlag`).
        case crashed
        /// The system reported a crash.
        case crash
        /// A shell command could not be stopped: the shell refuses commands until restart
        /// (`ShellTaint`).
        case shellStopped
    }

    private(set) var notice: Notice?
    @ObservationIgnored private var receiver: DiagnosticReceiver?

    /// Once per launch, before the first `phase(active:)`.
    func start() {
        guard receiver == nil else { return }
        AppLog.log(.info, .app, "launch \(AppLog.version)")
        let crashed = CrashFlag.takeCrashed()
        CrashFlag.arm()
        if crashed {
            notice = .crashed
            AppLog.log(.fault, .crash, "the last session crashed")
        } else if let began = AppLog.marker.unclean() {
            // Ended by the system or a debugger, not a fault of the app: no banner.
            AppLog.log(.warning, .crash, "the last session was ended while in front; it began at "
                + began.formatted(Date.ISO8601FormatStyle()))
        }
        let receiver = DiagnosticReceiver { [weak self] in
            Task { @MainActor in
                if self?.notice == nil { self?.notice = .crash }
            }
        }
        self.receiver = receiver
        MXMetricManager.shared.add(receiver)
    }

    /// The app came to the front or went to the background; `.inactive` (a system sheet
    /// over the app) leaves the marker as it is.
    func phase(active: Bool) {
        if active { AppLog.marker.mark() } else { AppLog.marker.clear() }
    }

    /// A command could not be stopped. Shown over any crash notice: it changes what the
    /// app can do now.
    func shellStopped() { notice = .shellStopped }

    func dismiss() { notice = nil }
}

/// MetricKit's diagnostic payloads, written to the log as one entry per report.
private final class DiagnosticReceiver: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private let crashed: @Sendable () -> Void

    init(crashed: @escaping @Sendable () -> Void) {
        self.crashed = crashed
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                AppLog.log(.fault, .crash, Self.describe(crash))
                crashed()
            }
            for hang in payload.hangDiagnostics ?? [] {
                AppLog.log(.error, .crash, "hang of \(hang.hangDuration) in \(hang.metaData.applicationBuildVersion)")
            }
            for exception in payload.cpuExceptionDiagnostics ?? [] {
                AppLog.log(.warning, .crash, "cpu exception: \(exception.totalCPUTime) over \(exception.totalSampledTime)")
            }
            for write in payload.diskWriteExceptionDiagnostics ?? [] {
                AppLog.log(.warning, .crash, "disk write exception: \(write.totalWritesCaused)")
            }
        }
    }

    /// Kind, reason and the call stack tree (symbolicated off the device by whoever the user
    /// shares it with); the log cuts it at its message cap.
    private static func describe(_ crash: MXCrashDiagnostic) -> String {
        var parts = ["crash in \(crash.metaData.applicationBuildVersion) on \(crash.metaData.osVersion)"]
        if let type = crash.exceptionType { parts.append("exception \(type)") }
        if let code = crash.exceptionCode { parts.append("code \(code)") }
        if let signal = crash.signal { parts.append("signal \(signal)") }
        if let reason = crash.terminationReason { parts.append("reason \(reason)") }
        parts.append(String(decoding: crash.callStackTree.jsonRepresentation(), as: UTF8.self))
        return parts.joined(separator: "; ")
    }
}
