// The C side of an ssh question: OpenSSH's read_passphrase() (patched in
// scripts/native/patches/openssh-*-ios.patch) finds `dusk_ssh_prompt` in the app with dlsym
// and calls it on the client's thread. The values match the DUSK_PROMPT_* macros of that
// patch. A Release build keeps the symbol through strip with scripts/native/app-exports.txt.
import Foundation

enum SSHPromptBridge {
    /// ssh's own yes/no (confirm(), ask_permission()).
    static let confirmFlag: Int32 = 0x2
    /// The host key was trusted in this run (accept-new); `fingerprint` is its fingerprint.
    static let newHostKeyFlag: Int32 = 0x4

    static let answered: Int32 = 0
    static let cancelled: Int32 = 1
    static let nobody: Int32 = 2
    static let declined: Int32 = 3
    static let keygenRefused: Int32 = 4

    /// Longest C string read from the client: more than any text the sheet shows, and than
    /// any host name ssh accepts (NI_MAXHOST).
    static let readLimit = 4096

    /// One question as the client tells it; every pointer may be NULL.
    struct CQuestion {
        var program: UnsafePointer<CChar>?
        var user: UnsafePointer<CChar>?
        var host: UnsafePointer<CChar>?
        var port: Int32 = 22
        var address: UnsafePointer<CChar>?
        var fingerprint: UnsafePointer<CChar>?
        var prompt: UnsafePointer<CChar>?
        var flags: Int32 = 0
    }

    /// Asks `broker` and writes the answer, NUL-terminated, into `answer` of `size` bytes.
    static func ask(_ broker: SSHPromptBroker, _ raw: CQuestion, answer: UnsafeMutablePointer<CChar>?,
                    size: Int) -> Int32 {
        guard let answer, size > 0 else { return cancelled }
        let outcome = broker.ask(question(raw)) { secret in secret.copy(into: answer, size: size) }
        switch outcome {
        case .answered: return answered
        case .cancelled: return cancelled
        case .declined: return declined
        case .keygenRefused: return keygenRefused
        case .nobody: return nobody
        }
    }

    static func question(_ raw: CQuestion) -> SSHPromptBroker.Question {
        let user = text(raw.user) ?? ""
        let destination = text(raw.host).map {
            SSHDestination(user: user, host: $0, port: Int(raw.port), address: text(raw.address))
        }
        let newKey = raw.flags & newHostKeyFlag != 0
        return SSHPromptBroker.Question(program: text(raw.program).flatMap(SSHProgram.init(entry:)),
                                        destination: destination,
                                        text: SSHPromptText.question(text(raw.prompt) ?? "", user: user),
                                        confirm: raw.flags & confirmFlag != 0,
                                        newHostKey: newKey ? SSHPromptText.plain(text(raw.fingerprint) ?? "", limit: 128) : nil)
    }

    /// A C string of the client, read up to `readLimit` bytes; invalid UTF-8 is replaced.
    private static func text(_ pointer: UnsafePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        let length = strnlen(pointer, readLimit)
        return pointer.withMemoryRebound(to: UInt8.self, capacity: length) {
            String(decoding: UnsafeBufferPointer(start: $0, count: length), as: UTF8.self)
        }
    }
}

/// read_passphrase()'s way to the user (`SSHPromptBridge`).
@_cdecl("dusk_ssh_prompt")
public func duskSSHPrompt(_ program: UnsafePointer<CChar>?, _ user: UnsafePointer<CChar>?,
                          _ host: UnsafePointer<CChar>?, _ port: Int32, _ address: UnsafePointer<CChar>?,
                          _ fingerprint: UnsafePointer<CChar>?, _ prompt: UnsafePointer<CChar>?, _ flags: Int32,
                          _ answer: UnsafeMutablePointer<CChar>?, _ size: Int) -> Int32 {
    let question = SSHPromptBridge.CQuestion(program: program, user: user, host: host, port: port, address: address,
                                             fingerprint: fingerprint, prompt: prompt, flags: flags)
    return SSHPromptBridge.ask(.shared, question, answer: answer, size: size)
}
