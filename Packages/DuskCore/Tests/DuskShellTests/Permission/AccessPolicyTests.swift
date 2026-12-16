import Foundation
import Testing
@testable import DuskShell

@Test func theChatsModeOverridesTheDefault() {
    #expect(AccessPolicy.mode(global: .ask, chat: "bypass") == .bypass)
    #expect(AccessPolicy.mode(global: .run, chat: nil) == .run)
    #expect(AccessPolicy.mode(global: .ask, chat: "everything") == .ask)
}
