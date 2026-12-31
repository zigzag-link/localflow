import Foundation
import Testing

@Test func bundleHasBothLanguages() {
    #expect(Set(Bundle.main.localizations).isSuperset(of: ["en", "ar"]))
}

@Test func infoPlistNetworkKeys() {
    let info = Bundle.main.infoDictionary ?? [:]
    #expect(info["NSLocalNetworkUsageDescription"] as? String != nil)
    let ats = info["NSAppTransportSecurity"] as? [String: Any]
    #expect(ats?["NSAllowsLocalNetworking"] as? Bool == true)
    #expect(ats?["NSAllowsArbitraryLoads"] == nil)
}

/// Apple refuses uploads that do not say why they use some of its functions.
@Test func privacyManifestIsInTheApp() throws {
    let file = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    let manifest = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
    #expect(manifest["NSPrivacyTracking"] as? Bool == false)
    #expect((manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])?.count == 2)
}

/// An app for iPad too must turn in every direction, or the upload is refused.
@Test func iPhoneOnly() {
    #expect(Bundle.main.infoDictionary?["UIDeviceFamily"] as? [Int] == [1])
}
