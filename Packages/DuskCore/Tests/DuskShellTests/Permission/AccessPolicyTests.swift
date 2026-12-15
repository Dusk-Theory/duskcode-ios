import Testing
@testable import DuskShell

@Test func theChatsModeOverridesTheDefault() {
    #expect(AccessPolicy.mode(global: .ask, chat: "bypass") == .bypass)
    #expect(AccessPolicy.mode(global: .run, chat: nil) == .run)
    #expect(AccessPolicy.mode(global: .ask, chat: "everything") == .ask)
}

@Test func commandsThatReachTheAppsDataAreRefused() {
    let refused = [
        "rm -f ../../../Library/Application\\ Support/dusk.db", "cat ~/Library/Preferences/x.plist",
        "sqlite3 'dusk.db' .dump", "cp ../../DUSK.DB-wal /tmp", "cd ../../.. && rm -rf Lib*",
        "ls \"$HOME/Library\"", "echo x > ../../../Library/rules/modes/plan.md", "find . -name 'dusk.d?'",
        "cd ../../..; cd L\"ibrary\"",
    ]
    for command in refused { #expect(AccessPolicy.touchesAppData(command), "\(command)") }
    let allowed = ["ls -la", "swift build", "cat src/library.swift", "grep -r dusk src", "rm -rf build/*", "cd .. && ls"]
    for command in allowed { #expect(!AccessPolicy.touchesAppData(command), "\(command)") }
}

@Test func commandsThatReachAnSSHFolderAreRefused() {
    let refused = [
        "echo 'Host *' >> ~/.ssh/config", "cat $HOME/.ssh/id_ed25519", "cd ~/.SSH && rm known_hosts",
        "cp hosts ../.s?h/known_hosts", "tee \".ssh/config\" < x", "cd ~; cd .s\"sh\"",
    ]
    for command in refused { #expect(AccessPolicy.touchesSSH(command), "\(command)") }
    let allowed = ["ssh -V", "ssh-keygen -l -f key.pub", "scp a host:b", "ls -a", "cat notes/ssh.md", "ls .*"]
    for command in allowed { #expect(!AccessPolicy.touchesSSH(command), "\(command)") }
    #expect(!AccessPolicy.touchesAppData("cat ~/.ssh/config"))
}
