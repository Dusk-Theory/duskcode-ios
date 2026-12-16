// The C side of an ssh question: OpenSSH's read_passphrase() (patched in
// scripts/native/patches/openssh-*-ios.patch) finds `dusk_ssh_prompt` in the app's executable
// with dlsym and calls it on the client's thread. The values match the DUSK_PROMPT_* macros
// of that patch.
import Foundation

enum SSHPromptBridge {
    /// The answer may show as it is typed.
    static let echoFlag: Int32 = 0x1

    static let answered: Int32 = 0
    static let cancelled: Int32 = 1
    static let nobody: Int32 = 2
    static let declined: Int32 = 3

    /// Longest C string read from the client: more than any text the sheet shows.
    static let readLimit = 4096

    /// Asks `broker` and writes the answer, NUL-terminated, into `answer` of `size` bytes.
    static func ask(_ broker: SSHPromptBroker, program: UnsafePointer<CChar>?, destination: UnsafePointer<CChar>?,
                    prompt: UnsafePointer<CChar>?, flags: Int32, answer: UnsafeMutablePointer<CChar>?, size: Int) -> Int32 {
        guard let answer, size > 0 else { return cancelled }
        let outcome = broker.ask(program: text(program) ?? "ssh", destination: text(destination),
                                 text: text(prompt) ?? "", echo: flags & echoFlag != 0) { secret in
            secret.copy(into: answer, size: size)
        }
        switch outcome {
        case .answered: return answered
        case .cancelled: return cancelled
        case .declined: return declined
        case .nobody: return nobody
        }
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
public func duskSSHPrompt(_ program: UnsafePointer<CChar>?, _ destination: UnsafePointer<CChar>?,
                          _ prompt: UnsafePointer<CChar>?, _ flags: Int32,
                          _ answer: UnsafeMutablePointer<CChar>?, _ size: Int) -> Int32 {
    SSHPromptBridge.ask(.shared, program: program, destination: destination, prompt: prompt, flags: flags,
                        answer: answer, size: size)
}
