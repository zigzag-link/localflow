import Testing
@testable import LocalFlowCore

@Test func parsesPCQR() {
    let q = QRLink("http://192.168.1.5:53318/?c=042917")
    #expect(q?.address == PCAddress(host: "192.168.1.5", port: 53318))
    #expect(q?.code == "042917")
    #expect(q?.address.baseURL.absoluteString == "http://192.168.1.5:53318")
}

@Test func codeIsOptional() {
    let q = QRLink("http://10.0.0.7:53320/")
    #expect(q != nil)
    #expect(q?.code == nil)
}

@Test(arguments: [
    "https://example.com/?c=123456", "http://example.com:53318/?c=123456", "http://8.8.8.8:53318/?c=123456",
    "http://172.32.0.1:53318/?c=123456", "http://192.168.1.300:53318/", "https://192.168.1.5:53318/?c=123456",
    "http://010.0.0.1:53318/?c=123456", "http://192.168.01.5:53318/?c=123456", "hello", "", "http://192.168.1.5:53318/share/abc/",
])
func rejectsOthers(_ text: String) {
    #expect(QRLink(text) == nil)
}

@Test func codeMustBeSixDigits() {
    let q = QRLink("http://192.168.1.5:53318/?c=12ab")
    #expect(q != nil)
    #expect(q?.code == nil)
}
