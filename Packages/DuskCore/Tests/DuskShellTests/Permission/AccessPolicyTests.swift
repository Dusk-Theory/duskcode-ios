import Foundation
import Testing
@testable import DuskShell

@Test func theChatsModeOverridesTheDefault() {
    #expect(AccessPolicy.mode(global: .ask, chat: "bypass") == .bypass)
    #expect(AccessPolicy.mode(global: .run, chat: nil) == .run)
    #expect(AccessPolicy.mode(global: .ask, chat: "everything") == .ask)
}

@Test func commandsThatReachTheAppsDataAreRefused() {
    let home = "/var/mobile/Containers/Data/Application/0A1B-2C3D"
    let library = [home + "/Library", "/private" + home + "/Library"]
    let refused = [
        "rm -f ../../../Library/Application\\ Support/dusk.db", "sqlite3 'dusk.db' .dump", "cp ../../DUSK.DB-wal /tmp",
        "find . -name 'dusk.d?'", "ls \(home)/Library", "cat '/private\(home)/Library/Preferences/x.plist'",
        "rm -rf \(home)/Documents/../Library/Caches", "ls /var/mobile/Containers/Data/Application/*/Lib*/",
        "tar cf x.tar --directory=\(home)/library .", "cp a \"\(home)//Library/\"",
        // A line that changes folder or builds words is read the old, conservative way.
        "cd ../../.. && rm -rf Lib*", "cd ../../..; cd L\"ibrary\"", "cd ~/../.. && rm -rf Library/Application\\ Support",
        "pushd ../../.. && ls library", "cd /; ls Library", "eval rm -rf Library", "ls $(echo ../../..)/Library",
        "ls `pwd`/../Library",
    ]
    for command in refused { #expect(AccessPolicy.touchesAppData(command, library: library), "\(command)") }
    // A folder called library is not the app's: only the container's absolute path is.
    let allowed = [
        "ls -la", "swift build", "cat src/library.swift", "grep -r dusk src", "rm -rf build/*", "cd .. && ls",
        "ls src/library", "cat ~/Library/notes.md", "ls \(home)/Documents/Library",
        "ls /usr/lib", "ls \(home)/Libraryx",
    ]
    for command in allowed { #expect(!AccessPolicy.touchesAppData(command, library: library), "\(command)") }
}

@Test func pathsThroughHomeAndTheWorkingFolderAreResolved() {
    let home = "/var/mobile/Containers/Data/Application/0A1B-2C3D"
    let library = [home + "/Library"]
    let shell = home + "/Documents/workspace"
    let pwd = shell + "/demo"
    for command in ["ls ~/../../Library", "rm -rf $HOME/../../Library/Caches", "cat ../../../Library/x",
                    "ls ${HOME}/../../Library", "cd ../../.. && ls ./Library", "cd ~/../.. && rm -rf Library/Application\\ Support"] {
        #expect(AccessPolicy.touchesAppData(command, library: library, home: shell, pwd: pwd), "\(command)")
    }
    for command in ["ls Library", "cat src/library/a.swift", "ls ../Library", "ls ~/Library", "cd src && make"] {
        #expect(!AccessPolicy.touchesAppData(command, library: library, home: shell, pwd: pwd), "\(command)")
    }
}

@Test func theContainerLibraryIsNamedBothWays() {
    #expect(AccessPolicy.containerLibrary.contains(NSHomeDirectory() + "/Library"))
    #expect(AccessPolicy.containerLibrary.count == 2)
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
