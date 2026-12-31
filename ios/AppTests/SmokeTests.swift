import Foundation
import Testing

@Test func bundleHasBothLanguages() {
    #expect(Set(Bundle.main.localizations).isSuperset(of: ["en", "ar"]))
}

@Test func infoPlistNetworkKeys() {
    let info = Bundle.main.infoDictionary ?? [:]
    #expect(info["NSBonjourServices"] as? [String] == ["_localflow._tcp"])
    #expect(info["NSLocalNetworkUsageDescription"] as? String != nil)
    let ats = info["NSAppTransportSecurity"] as? [String: Any]
    #expect(ats?["NSAllowsLocalNetworking"] as? Bool == true)
    #expect(ats?["NSAllowsArbitraryLoads"] == nil)
}
