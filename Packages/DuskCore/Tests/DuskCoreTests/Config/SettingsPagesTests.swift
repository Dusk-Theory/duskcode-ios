import Testing
@testable import DuskCore

@Test func everyRowHasAPageAndEveryPageAGroupInOrder() {
    #expect(SettingsGroup.allCases.flatMap(\.pages) == SettingsPage.allCases)
    #expect(SettingsPage.allCases.allSatisfy { !$0.rows.isEmpty })
    #expect(SettingRow.allCases.filter { $0.matches("timeout", title: "") }.map(\.page) == [.limits, .limits])
    #expect(SettingRow.keys.matches("keychain", title: "Keys") && !SettingRow.keys.matches("", title: "Keys"))
    #expect(SettingsPage.owner(of: .invalidTimeout) == .limits && SettingsPage.owner(of: .httpsRequired) == .models)
    #expect(SettingsPage.owner(of: .busy) == nil)
}
