// What the ssh sheet shows of text it cannot trust (`SSHPromptText`, `SSHDestination`): one
// plain line capped in Unicode scalars, the host whole and in a form a look-alike letter
// cannot hide in, the user cut and flagged, and this device told apart.
import Foundation
import Testing
@testable import DuskCode

@Suite struct SSHPromptTextTests {
    @Test func remoteTextIsShownAsOnePlainLine() {
        let hostile = "Password\u{1B}[2J\u{1B}]0;title\u{07}\n\u{202E}lanigiro\u{202C}\t for\u{200B}  root:\r\n"
        #expect(SSHPromptText.question(hostile) == "Password [2J ]0;title lanigiro for root:")
    }

    /// The cap counts scalars, so letters that each carry marks cannot stretch it, and a
    /// letter keeps at most two marks.
    @Test func textIsCappedInScalarsAndMarksAreThinned() {
        let long = String(repeating: "a", count: 1000)
        let cut = SSHPromptText.question(long)
        #expect(cut.unicodeScalars.count == SSHPromptText.questionLimit)
        #expect(cut.hasSuffix("…"))
        let decomposed = String(repeating: "e\u{301}", count: 400)
        #expect(SSHPromptText.question(decomposed).unicodeScalars.count == SSHPromptText.questionLimit)
        let zalgo = "a" + String(repeating: "\u{301}", count: 50) + "b\u{20DD}\u{20DD}\u{20DD}"
        #expect(SSHPromptText.question(zalgo) == "a\u{301}\u{301}b\u{20DD}\u{20DD}")
    }

    /// ssh names user and host in a prompt; the host may be a HostKeyAlias, so the sheet
    /// drops it and shows the destination ssh reached instead.
    @Test func theHostInsideAPromptIsDropped() {
        #expect(SSHPromptText.question("(some@bank.example) Verification code: ", user: "some") == "Verification code:")
        #expect(SSHPromptText.question("some@bank.example's password: ", user: "some") == "Password:")
        #expect(SSHPromptText.question("(other@bank.example) Code: ", user: "some") == "(other@bank.example) Code:")
        #expect(SSHPromptText.question("Enter passphrase for key '/k': ", user: "") == "Enter passphrase for key '/k':")
    }

    @Test func theUserIsCutAndFlaggedButTheHostIsWhole() {
        let host = String(repeating: "h", count: 250) + ".example"
        let user = "root@bank.example" + String(repeating: "x", count: 100)
        let destination = SSHDestination(user: user, host: host, port: 2222, address: nil)
        #expect(destination.host == host)
        #expect(destination.user.unicodeScalars.count == SSHDestination.userLimit)
        #expect(destination.userHasAt)
        #expect(!destination.hostIsUnusual)
        #expect(destination.port == 2222)
    }

    @Test func aHostInAnotherScriptIsShownAsPunycode() {
        #expect(SSHDestination.visible("bücher.example") == ("xn--bcher-kva.example", true))
        // A Cyrillic "а" posing as a Latin one.
        #expect(SSHDestination.visible("аpple.com") == ("xn--pple-43d.com", true))
        #expect(SSHDestination.visible("пример.рф").text == "xn--e1afmkfd.xn--p1ai")
        #expect(SSHDestination.visible("a\u{301}b").text == "xn--ab-8tb")
        #expect(SSHDestination.visible("host\u{1B}[2J\u{202E}.example") == ("host\\u{1b}[2J\\u{202e}.example", true))
        #expect(SSHDestination.visible("plain-host.example:22") == ("plain-host.example:22", false))
    }

    @Test func thisDeviceIsKnownInEveryForm() {
        for name in ["localhost", "LOCALHOST.", "dev.localhost", "127.0.0.1", "127.1", "2130706433", "0.0.0.0",
                     "::1", "[::1]", "::", "::ffff:127.0.0.1", "127.255.0.9"] {
            #expect(SSHDestination.isLoopback(name), "\(name)")
        }
        for name in ["10.100.10.82", "example.com", "127.example.com", "fe80::1%lo0", "::2", "128.0.0.1", ""] {
            #expect(!SSHDestination.isLoopback(name), "\(name)")
        }
        #expect(SSHDestination(user: "u", host: "dev.example", port: 22, address: "::1").isThisDevice)
        #expect(!SSHDestination(user: "u", host: "dev.example", port: 22, address: "10.0.0.1").isThisDevice)
    }
}
