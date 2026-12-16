import Testing

@testable import AtelierGallery

struct ContentDispositionTests {
  @Test func prefersExtendedFilename() {
    let header = #"attachment; filename="Caf_ 12-42.png"; filename*=UTF-8''Caf%C3%A9%2012-42.png"#
    #expect(ContentDisposition.filename(from: header) == "Café 12-42.png")
  }

  @Test func fallsBackToQuotedFilename() {
    #expect(ContentDisposition.filename(from: #"attachment; filename="Portraits 3-7.png""#) == "Portraits 3-7.png")
  }

  @Test func handlesEscapesAndSemicolonsInQuotes() {
    #expect(ContentDisposition.filename(from: #"attachment; filename="a \"b\"; c.png""#) == #"a "b"; c.png"#)
  }

  @Test func acceptsTokenFilename() {
    #expect(ContentDisposition.filename(from: "attachment; filename=plain.png") == "plain.png")
  }

  @Test func ignoresNonUTF8ExtendedFilename() {
    let header = #"attachment; filename="ok.png"; filename*=ISO-8859-1''caf%E9.png"#
    #expect(ContentDisposition.filename(from: header) == "ok.png")
  }

  @Test func stripsPathComponentsAndLeadingDots() {
    #expect(ContentDisposition.filename(from: #"attachment; filename="../../etc/passwd""#) == "passwd")
    #expect(ContentDisposition.filename(from: #"attachment; filename=".hidden.png""#) == "hidden.png")
  }

  @Test func missingOrEmptyGivesNil() {
    #expect(ContentDisposition.filename(from: nil) == nil)
    #expect(ContentDisposition.filename(from: "attachment") == nil)
    #expect(ContentDisposition.filename(from: #"attachment; filename="""#) == nil)
  }
}
