import Foundation
import Testing
@testable import DuskCore

private let body = "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW\nQyNTUxOQAAACDzYB1sDp2w7qkQnGCq4sNjmKCDHnmLV4IabWxVLm0g0wAAAJg2Y3TlNmN0"
private let openSSH = "-----BEGIN OPENSSH PRIVATE KEY-----\n\(body)\n-----END OPENSSH PRIVATE KEY-----"

@Test func privateKeyBlocksAreRedacted() {
    let labels = ["OPENSSH PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY", "PRIVATE KEY", "ENCRYPTED PRIVATE KEY",
                  "DSA PRIVATE KEY", "PGP PRIVATE KEY BLOCK"]
    for label in labels {
        let text = "before\n-----BEGIN \(label)-----\n\(body)\n-----END \(label)-----\nafter"
        #expect(KeyRedaction.redact(text) == "before\n[private key redacted]\nafter", "\(label)")
    }
    // Two keys, text between them kept; a key inside one line of JSON.
    #expect(KeyRedaction.redact("\(openSSH)\nmiddle\n\(openSSH)") == "[private key redacted]\nmiddle\n[private key redacted]")
    let json = #"{"key":"-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBg\n-----END PRIVATE KEY-----\n","ok":1}"#
    #expect(KeyRedaction.redact(json) == #"{"key":"[private key redacted]\n","ok":1}"#)
}

@Test func publicMaterialStays() {
    let kept = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPNgHWwOnbDuqRCcYKri w@host",
        "-----BEGIN CERTIFICATE-----\nMIIBszCCAVmgAwIBAgIU\n-----END CERTIFICATE-----",
        "-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYI\n-----END PUBLIC KEY-----",
        "grep -r 'PRIVATE KEY' .", "private notes", "",
    ]
    for text in kept { #expect(KeyRedaction.redact(text) == text, "\(text)") }
}

@Test func cutOffKeysAreRedactedToo() {
    // Output cut after the BEGIN line: everything after it goes.
    #expect(KeyRedaction.redact("x\n-----BEGIN OPENSSH PRIVATE KEY-----\n\(body)") == "x\n[private key redacted]")
    // Output cut before it: the base64 lines above the END line go, the rest stays.
    let headless = "$ tail key\n\(body)\n-----END OPENSSH PRIVATE KEY-----\ndone"
    #expect(KeyRedaction.redact(headless) == "$ tail key\n[private key redacted]\ndone")
    // A nested BEGIN inside a broken header is still found.
    #expect(KeyRedaction.redact("-----BEGIN -----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----")
        == "-----BEGIN [private key redacted]")
}

@Test func puttyPrivateLinesAreRedacted() {
    let ppk = """
    PuTTY-User-Key-File-3: ssh-ed25519
    Encryption: none
    Public-Lines: 2
    AAAAC3NzaC1lZDI1NTE5AAAAIPNgHWwOnbDuqRCcYKri
    Private-Lines: 1
    AAAAIBnUZ8Wvo2WYW5sJWfkLuhzT0ZMPb1T5dzw8V+O
    Private-MAC: 6e1c9c0d3b5a
    """
    let redacted = KeyRedaction.redact(ppk)
    #expect(!redacted.contains("AAAAIBnUZ8Wvo2WYW5sJWfkLuhzT0ZMPb1T5dzw8V+O") && !redacted.contains("6e1c9c0d3b5a"))
    #expect(redacted.contains("Public-Lines: 2\nAAAAC3NzaC1lZDI1NTE5AAAAIPNgHWwOnbDuqRCcYKri"))
}

@Test func numberedGrepAndDiffLinesAreKeyLines() {
    // A page of read_file that starts after the BEGIN line.
    let page = "    12\tQyNTUxOQAAACDzYB1sDp2w7qkQnGCq4sNjmKCDHnmLV4Ia\n    13\tbWxVLm0g0wAAAJg2Y3TlNmN0AAAAC3NzaC1lZDI1NTE5\n"
        + "    14\t-----END OPENSSH PRIVATE KEY-----\n    15\tdone"
    #expect(KeyRedaction.redact(page) == "[private key redacted]\n    15\tdone")
    let grep = "id:3:QyNTUxOQAAACDzYB1sDp2w7qkQnGCq4sNjmKCDHnmLV4Ia\nid:4:-----END RSA PRIVATE KEY-----"
    #expect(KeyRedaction.redact(grep) == "[private key redacted]")
    let diff = "@@ -1,3 +0,0 @@\n-QyNTUxOQAAACDzYB1sDp2w7qkQnGCq4sNjmKCDHnmLV4Ia\n------END EC PRIVATE KEY-----"
    #expect(KeyRedaction.redact(diff) == "@@ -1,3 +0,0 @@\n[private key redacted]")
    let putty = "     5\tPrivate-Lines: 1\n     6\tAAAAIBnUZ8Wvo2WYW5sJWfkLuhzT0ZMPb1T5dzw8V+O"
    #expect(KeyRedaction.redact(putty) == "[private key redacted]")
}

@Test func encodedAndOtherKeysAreRedacted() {
    let base64 = Data(openSSH.utf8).base64EncodedString()
    #expect(KeyRedaction.redact("client-key-data: \(base64)\nnext: 1") == "client-key-data: [private key redacted]\nnext: 1")
    #expect(KeyRedaction.redact("echo \(body)") == "echo [private key redacted]")
    let hex = Data("-----BEGIN RSA PRIVATE KEY-----".utf8).map { String(format: "%02x", $0) }.joined()
    #expect(KeyRedaction.redact("00000000: \(hex) ok") == "00000000: [private key redacted] ok")
    #expect(KeyRedaction.redact("# public key: age1ql3z\nAGE-SECRET-KEY-1QQPVZ8Y2YF6E5F3N0S2") == "# public key: age1ql3z\n[private key redacted]")
    let wireguard = "[Interface]\nPrivateKey = yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\nAddress = 10.0.0.2/32"
    #expect(KeyRedaction.redact(wireguard) == "[Interface]\nPrivateKey = [private key redacted]\nAddress = 10.0.0.2/32")
    let ssh2 = "x\n---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----\nComment: k\nP2/56wAAAi4AAAA3\n---- END SSH2 ENCRYPTED PRIVATE KEY ----\ny"
    #expect(KeyRedaction.redact(ssh2) == "x\n[private key redacted]\ny")
    #expect(KeyRedaction.redact("PrivateKeyFile = none") == "PrivateKeyFile = none")
}

@Test func keyFilesAreKnownByTheirStart() {
    for text in ["\n  " + openSSH, "-----BEGIN RSA PRIVATE KEY-----\nx", "---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----",
                 "PuTTY-User-Key-File-3: ssh-ed25519", body, "AGE-SECRET-KEY-1QQ", Data(openSSH.utf8).base64EncodedString()] {
        #expect(KeyRedaction.isKeyFile(text), "\(text.prefix(30))")
    }
    for text in ["-----BEGIN CERTIFICATE-----\nx", "ssh-ed25519 AAAA", "notes\n" + openSSH, ""] {
        #expect(!KeyRedaction.isKeyFile(text), "\(text.prefix(30))")
    }
}

/// Never longer than the input plus a placeholder per key, never a crash, and idempotent.
@Test func redactionIsTotalOnRandomText() {
    let pieces = ["-----BEGIN ", "-----END ", "PRIVATE KEY", "-----", "\n", "AAAAB3NzaC1yc2EAAAADAQABAAAB", "x", " ",
                  "OPENSSH ", "Private-Lines: 3", "é", "LS0tLS1CRUdJTi", "PrivateKey = ", "\t", "12:", "AGE-SECRET-KEY-1",
                  "---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----"]
    var generator = SystemRandomNumberGenerator()
    for _ in 0..<5000 {
        let text = (0..<Int.random(in: 0...30, using: &generator)).map { _ in pieces.randomElement(using: &generator)! }.joined()
        let once = KeyRedaction.redact(text)
        #expect(KeyRedaction.redact(once) == once, "\(text.debugDescription)")
        #expect(!once.contains("-----BEGIN OPENSSH PRIVATE KEY-----"), "\(text.debugDescription)")
    }
}

/// A tool that hands back a private key, as read_file of `~/.ssh/id_ed25519` would.
private struct KeyTool: AgentTool {
    var name: String { "key" }
    var access: ToolAccess { .read }
    var description: String { "Print a key." }
    var schema: ToolSchema { ToolSchema([]) }
    func summary(_ arguments: ToolArguments) -> String { "Key" }
    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        ToolOutput(text: "id_ed25519:\n" + openSSH)
    }
}

@Test func theModelAndTheStoreNeverSeeAKey() async throws {
    let f = try await Fixture(tools: ToolCatalog([TerminalTool(), KeyTool()]))
    try await f.connect()
    let seen = Recorder()
    f.provider.run { _, handlers in
        seen.add(try await handlers.ask(call(1, "cat ~/.ssh/id_ed25519")))
        seen.add(try await handlers.ask(Command(id: 2, text: "key", server: endpoint, timeout: 10, tool: "key", arguments: "{}")))
        return "done"
    }
    _ = try await f.engine.execute(.send(text: "show"))
    let command = try await f.command()
    _ = try await f.engine.execute(.toolResult(ToolResult(id: command.id, output: "$ cat\n" + openSSH + "\n")))
    let done = try await f.idle()
    #expect(seen.values == ["$ cat\n[private key redacted]\n", "id_ed25519:\n[private key redacted]"])
    #expect(done.messages[0].actions.map(\.output) == seen.values)
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var values: [String] { lock.withLock { items } }
    func add(_ value: String) { lock.withLock { items.append(value) } }
}
