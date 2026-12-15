// The original's net/public.rs tests, plus numeric host forms the system resolver accepts.
import Testing
@testable import DuskCore

private func isPublic(_ text: String) -> Bool {
    PublicAddress.isPublic(IPAddress(text)!)
}

private func at(_ addresses: [String]) -> [IPAddress] { addresses.map { IPAddress($0)! } }

@Test func thisMachineAndPrivateNetworksAreNotPublic() {
    for address in ["127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254",
                    "100.64.0.1", "100.127.255.255", "0.0.0.0", "0.1.2.3", "255.255.255.255", "::1", "::",
                    "fe80::1", "fc00::1", "fd00:ec2::254", "fec0::1"] {
        #expect(!isPublic(address), "\(address)")
    }
}

@Test func multicastAndReservedBlocksAreNotPublic() {
    for address in ["224.0.0.1", "239.255.255.250", "240.0.0.1", "ff02::1", "100::1"] {
        #expect(!isPublic(address), "\(address)")
    }
}

@Test func documentationAndProtocolBlocksAreNotPublic() {
    for address in ["192.0.0.1", "192.0.2.1", "198.51.100.1", "203.0.113.1", "2001:db8::1", "3fff::1", "3fff:fff::1",
                    "2001::1", "2001:1ff::1"] {
        #expect(!isPublic(address), "\(address)")
    }
}

@Test func theFakeIPRangeIsNotPublic() {
    for address in ["198.18.0.1", "198.19.255.255"] {
        #expect(!isPublic(address))
        #expect(PublicAddress.isFakeIP(IPAddress(address)!))
    }
    #expect(isPublic("198.17.255.255"))
    #expect(isPublic("198.20.0.1"))
    #expect(!PublicAddress.isFakeIP(IPAddress("198.20.0.1")!))
}

@Test func sixToFourAndItsRelayAreNotPublic() {
    for address in ["2002:7f00:1::", "2002:a00:1::", "2002:808:808::1", "192.88.99.1"] {
        #expect(!isPublic(address), "\(address)")
    }
}

@Test func mappedIPv4IsJudgedAsTheIPv4ItCarries() {
    for address in ["::ffff:127.0.0.1", "::ffff:10.0.0.1", "::ffff:169.254.169.254", "::ffff:198.18.0.1"] {
        #expect(!isPublic(address), "\(address)")
    }
    #expect(isPublic("::ffff:8.8.8.8"))
}

@Test func nat64IsJudgedAsTheIPv4ItCarries() {
    for address in ["64:ff9b::a9fe:a9fe", "64:ff9b::7f00:1", "64:ff9b::a00:1"] {
        #expect(!isPublic(address), "\(address)")
    }
    #expect(isPublic("64:ff9b::808:808"))
    #expect(!isPublic("64:ff9b:1::808:808"))
}

@Test func otherWaysToWriteAnIPv4AddressAreNotPublic() {
    for address in ["::7f00:1", "::a00:1", "::ffff:0:7f00:1", "::ffff:0:808:808", "64:ff9b::c612:1", "2001:20::1"] {
        #expect(!isPublic(address), "\(address)")
    }
}

@Test func publicAddressesPass() {
    for address in ["1.1.1.1", "8.8.8.8", "149.154.167.220", "2606:4700::1111", "2a00:1450:4001::1", "2001:4860:4860::8888"] {
        #expect(isPublic(address), "\(address)")
    }
}

@Test func aFakeIPNamePassesOnlyWhenAllItsAddressesAreFake() {
    #expect(PublicAddress.mayConnect(host: "example.com", addresses: at(["198.18.0.7"])))
    #expect(!PublicAddress.mayConnect(host: "198.18.0.7", addresses: at(["198.18.0.7"])))
    #expect(!PublicAddress.mayConnect(host: "example.com", addresses: at(["198.18.0.7", "10.0.0.1"])))
    #expect(!PublicAddress.mayConnect(host: "example.com", addresses: []))
    #expect(PublicAddress.mayConnect(host: "example.com", addresses: at(["8.8.8.8"])))
    #expect(!PublicAddress.mayConnect(host: "example.com", addresses: at(["8.8.8.8", "127.0.0.1"])))
    #expect(!PublicAddress.mayConnect(host: "example.com", addresses: at(["::ffff:198.18.0.7"])))
    #expect(!PublicAddress.mayConnect(host: "example.com", addresses: at(["64:ff9b::c612:7"])))
    #expect(PublicAddress.mayConnect(host: "example.com", addresses: at(["::ffff:8.8.8.8"])))
    // A number the resolver reads as an address is not a name, however it is written.
    #expect(!PublicAddress.mayConnect(host: "3323068417", addresses: at(["198.18.0.1"]), numeric: true))
}

@Test func literalsAreStrict() {
    #expect(IPAddress("127.1") == nil)
    #expect(IPAddress("[::1]") == IPAddress("::1"))
    #expect(IPAddress("2606:4700::1111")?.description == "2606:4700::1111")
}

@Test func theResolverKnowsNumbersInEveryForm() async throws {
    let resolver = SystemResolver()
    let decimal = try await resolver.resolve("2130706433")
    #expect(decimal.numeric && decimal.addresses == [IPAddress("127.0.0.1")!])
    let local = try await resolver.resolve("localhost")
    #expect(!local.numeric)
    #expect(!PublicAddress.mayConnect(host: "localhost", addresses: local.addresses, numeric: local.numeric))
}
