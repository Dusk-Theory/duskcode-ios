// What a background job printed and how its end reads: each stream keeps its first 8 KiB
// and last 24 KiB (the original's HeadTail), the result is the exit line and the streams
// (`report`), and the message a finished job leaves in its chat has a header the transcript
// reads back (`job_message`, `JobResult`), all as in the original (core/src/tools/console/run
// and protocol/src/thread/run/job.rs).
import Foundation

/// One stream of a job: its first `head` bytes and last `tail` bytes, and how many were cut
/// between them. Keeps reading past the cap, so a chatty command is never held up.
public struct JobStream: Sendable, Equatable {
    public static let head = 8 * 1024
    public static let tail = 24 * 1024

    private var first = Data()
    private var last = Data()
    private(set) var dropped = 0

    public init() {}

    public mutating func push(_ bytes: Data) {
        var bytes = bytes[...]
        let room = Self.head - first.count
        if room > 0 {
            first.append(bytes.prefix(room))
            bytes = bytes.dropFirst(room)
        }
        guard !bytes.isEmpty else { return }
        last.append(bytes)
        let over = last.count - Self.tail
        if over > 0 {
            last.removeFirst(over)
            dropped += over
        }
    }

    public var text: String {
        let head = String(decoding: first, as: UTF8.self)
        let tail = String(decoding: last, as: UTF8.self)
        return dropped == 0 ? head + tail : "\(head)\n[\(dropped) bytes cut]\n\(tail)"
    }
}

/// How a job's command ended.
public enum JobEnd: Sendable, Equatable {
    /// It exited with this status.
    case exited(Int32)
    /// `jobs(action=cancel)`, the side panel's Stop, or its chat was deleted.
    case cancelled
    /// Its time ran out.
    case timedOut
    /// It could not be run or waited for; the words say why.
    case failed(String)
}

/// How a job stands, as the model and the side panel read it.
public enum JobStatus: String, Codable, Sendable {
    case running, completed, failed, cancelled
    case timedOut = "timed_out"
    /// The app stopped before the job's outcome was recorded; it is never started again.
    case interrupted
}

enum JobReport {
    /// What the model reads when the app stopped while a job ran.
    static let interrupted = "The application stopped before this job's outcome was recorded. "
        + "Its effects are unknown; it was not restarted."

    /// The status and result of a job that ended `end` after printing `stdout` and `stderr`.
    /// A finished command is judged by its exit code; a cancelled or timed-out one keeps that.
    static func result(_ end: JobEnd, stdout: String, stderr: String) -> (JobStatus, String) {
        let (status, first, failure): (JobStatus, String, String?) = switch end {
        case let .exited(code): (code == 0 ? .completed : .failed, "exit code: \(code)", nil)
        case .cancelled: (.cancelled, "exit code: none (stopped)", nil)
        case .timedOut: (.timedOut, "exit code: none (stopped)", nil)
        case let .failed(why): (.failed, "exit code: none (stopped)", why)
        }
        return (status, report(first, stdout: stdout, stderr: stderr, failure: failure))
    }

    /// The exit line, then each stream that has text, then the failure.
    static func report(_ first: String, stdout: String, stderr: String, failure: String? = nil) -> String {
        var output = first
        for (name, text) in [("stdout", stdout), ("stderr", stderr)] where !text.isEmpty {
            output += "\n\(name):\n\(text)"
        }
        if let failure { output += "\n\(failure)" }
        return output
    }

    static let header = "[background job "
    static let finished = " finished: "

    /// The message a finished job leaves in its chat: a header for the model, then the result.
    static func message(job: String, name: String, status: JobStatus, output: String) -> String {
        "\(header)\(job) \"\(name)\"\(finished)\(status.rawValue)]\n\(output)"
    }
}

/// A job's message as the transcript shows it. Only for a message of role "job": the text
/// alone never makes one.
public struct JobResult: Sendable, Equatable {
    /// What the job does.
    public var name: String
    /// How it ended (a `JobStatus` raw value); empty when the message has no header.
    public var status: String
    public var output: String

    public init(_ content: String) {
        let (first, rest) = content.firstIndex(of: "\n").map { (String(content[..<$0]), String(content[content.index(after: $0)...])) }
            ?? (content, "")
        guard first.hasPrefix(JobReport.header), first.hasSuffix("]"),
              let cut = first.dropLast().range(of: JobReport.finished, options: .backwards) else {
            (name, status, output) = ("", "", content)
            return
        }
        let head = first[first.index(first.startIndex, offsetBy: JobReport.header.count)..<cut.lowerBound]
        name = head.firstIndex(of: " ").map { String(head[head.index(after: $0)...]).trimmingCharacters(in: ["\""]) } ?? ""
        status = String(first.dropLast()[cut.upperBound...])
        output = rest
    }

    /// It ended any other way than well.
    public var failed: Bool { !status.isEmpty && status != JobStatus.completed.rawValue }
}
