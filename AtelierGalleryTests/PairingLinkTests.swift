import Foundation
import Testing

@testable import AtelierGallery

struct PairingLinkTests {
  private func link(_ string: String, loopback: Bool = false) throws(PairingError) -> PairingLink {
    try PairingLink(url: URL(string: string)!, allowsLoopbackHTTP: loopback)
  }

  @Test func parsesAPairingLink() throws {
    let link = try link(
      "ateliergallery://connect?v=1&name=Studio%20Mac&url=https%3A%2F%2Fstudio.tail1234.ts.net%2Fgallery%2Fv1&token=abc-DEF_123"
    )
    #expect(link.name == "Studio Mac")
    #expect(link.baseURL.absoluteString == "https://studio.tail1234.ts.net/gallery/v1")
    #expect(link.token == "abc-DEF_123")
  }

  @Test func nameFallsBackToTheHost() throws {
    let link = try link("ateliergallery://connect?v=1&url=https%3A%2F%2Fstudio.ts.net%2Fgallery%2Fv1&token=abc")
    #expect(link.name == "studio.ts.net")
  }

  @Test func normalisesTrailingSlashAndMissingPath() throws {
    #expect(
      try link("ateliergallery://connect?v=1&url=https%3A%2F%2FStudio.ts.net%2Fgallery%2Fv1%2F&token=abc").baseURL.absoluteString
        == "https://studio.ts.net/gallery/v1")
    #expect(
      try link("ateliergallery://connect?v=1&url=https%3A%2F%2Fstudio.ts.net&token=abc").baseURL.absoluteString
        == "https://studio.ts.net/gallery/v1")
  }

  @Test(arguments: [
    ("https://connect?v=1&url=https%3A%2F%2Fa.ts.net&token=abc", PairingError.notPairingLink),
    ("ateliergallery://other?v=1&url=https%3A%2F%2Fa.ts.net&token=abc", .notPairingLink),
    ("ateliergallery://connect?v=2&url=https%3A%2F%2Fa.ts.net&token=abc", .unsupportedVersion),
    ("ateliergallery://connect?url=https%3A%2F%2Fa.ts.net&token=abc", .unsupportedVersion),
    ("ateliergallery://connect?v=1&token=abc", .invalidServerURL),
    ("ateliergallery://connect?v=1&url=ftp%3A%2F%2Fa.ts.net&token=abc", .invalidServerURL),
    ("ateliergallery://connect?v=1&url=http%3A%2F%2Fa.ts.net%2Fgallery%2Fv1&token=abc", .insecureURL),
    ("ateliergallery://connect?v=1&url=https%3A%2F%2Fa.ts.net", .missingToken),
    ("ateliergallery://connect?v=1&url=https%3A%2F%2Fa.ts.net&token=", .missingToken),
    ("ateliergallery://connect?v=1&url=https%3A%2F%2Fa.ts.net&token=a%2Bb%2Fc", .invalidToken),
  ])
  func rejectsBadLinks(string: String, expected: PairingError) {
    #expect(throws: expected) { try link(string) }
  }

  @Test func loopbackHTTPNeedsTheDebugAllowance() throws {
    let string = "ateliergallery://connect?v=1&url=http%3A%2F%2F127.0.0.1%3A7862%2Fgallery%2Fv1&token=abc"
    #expect(throws: PairingError.insecureURL) { try link(string, loopback: false) }
    #expect(try link(string, loopback: true).baseURL.absoluteString == "http://127.0.0.1:7862/gallery/v1")
    let notLoopback = "ateliergallery://connect?v=1&url=http%3A%2F%2F192.168.1.5%3A7862&token=abc"
    #expect(throws: PairingError.insecureURL) { try link(notLoopback, loopback: true) }
  }

  @Test func debugBuildsAllowLoopback() {
    #if DEBUG
    #expect(PairingLink.allowsLoopbackHTTP)
    #else
    #expect(!PairingLink.allowsLoopbackHTTP)
    #endif
  }

  @Test func manualBareHostBecomesHTTPSGalleryURL() throws {
    let link = try PairingLink(manualHost: "  studio.tail1234.ts.net ", token: " abc= ", allowsLoopbackHTTP: false)
    #expect(link.baseURL.absoluteString == "https://studio.tail1234.ts.net/gallery/v1")
    #expect(link.token == "abc=")
    #expect(link.name == "studio.tail1234.ts.net")
  }

  @Test func manualFullURLKeepsItsPath() throws {
    let link = try PairingLink(manualHost: "https://studio.ts.net/custom/v1/", token: "abc", allowsLoopbackHTTP: false)
    #expect(link.baseURL.absoluteString == "https://studio.ts.net/custom/v1")
  }

  @Test func manualLoopbackUsesHTTPOnlyWhenAllowed() throws {
    let allowed = try PairingLink(manualHost: "127.0.0.1:7862", token: "abc", allowsLoopbackHTTP: true)
    #expect(allowed.baseURL.absoluteString == "http://127.0.0.1:7862/gallery/v1")
    let localhost = try PairingLink(manualHost: "http://localhost:7862", token: "abc", allowsLoopbackHTTP: true)
    #expect(localhost.baseURL.absoluteString == "http://localhost:7862/gallery/v1")
    let release = try PairingLink(manualHost: "127.0.0.1:7862", token: "abc", allowsLoopbackHTTP: false)
    #expect(release.baseURL.absoluteString == "https://127.0.0.1:7862/gallery/v1")
    #expect(throws: PairingError.insecureURL) {
      try PairingLink(manualHost: "http://localhost:7862", token: "abc", allowsLoopbackHTTP: false)
    }
  }

  @Test func manualEntryValidatesInput() {
    #expect(throws: PairingError.invalidServerURL) { try PairingLink(manualHost: " ", token: "abc") }
    #expect(throws: PairingError.missingToken) { try PairingLink(manualHost: "a.ts.net", token: "  ") }
    #expect(throws: PairingError.invalidToken) { try PairingLink(manualHost: "a.ts.net", token: "has space") }
  }

  @Test func descriptionsNeverContainTheToken() {
    let link = PairingLink(name: "Studio", baseURL: URL(string: "https://studio.ts.net/gallery/v1")!, token: "secret-token")
    let request = ConnectRequest(link: link)
    for value in [link as Any, request as Any] {
      var dumped = ""
      dump(value, to: &dumped)
      #expect(!dumped.contains("secret-token"))
      #expect(!String(describing: value).contains("secret-token"))
      #expect(!String(reflecting: value).contains("secret-token"))
      #expect(!"\(value)".contains("secret-token"))
    }
    #expect(link.description.contains("studio.ts.net"))
  }

  @Test func demoPairingURLRoundTrips() throws {
    let link = try PairingLink(url: DemoFixtures.pairingURL)
    #expect(link == DemoFixtures.pairingLink)
  }
}
