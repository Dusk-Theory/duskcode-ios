import Testing
@testable import DuskCore

@Test func aSecretComesBackOnlyForItsEndpoint() throws {
    let store = MemorySecretStore()
    try store.save("sk-1", name: SecretBinding.provider("a"), endpoint: "https://api.example.org/v1/")
    #expect(try store.secret("provider/a", endpoint: "https://api.example.org/v1") == "sk-1")
    #expect(throws: SecretFailure.boundElsewhere) { try store.secret("provider/a", endpoint: "https://evil.example/v1") }
    #expect(try store.secret("provider/b", endpoint: "https://api.example.org/v1") == nil)
    #expect(try store.names() == ["provider/a"])
    try store.delete("provider/a")
    try store.delete("provider/a")
    #expect(try store.names().isEmpty)
}

@Test func theBindingIgnoresTrailingSlashesOnly() {
    #expect(SecretBinding.digest("https://h/v1") == SecretBinding.digest("https://h/v1//"))
    #expect(SecretBinding.digest("https://h/v1") != SecretBinding.digest("https://h/v2"))
    #expect(SecretBinding.digest("x").count == 64)
}
