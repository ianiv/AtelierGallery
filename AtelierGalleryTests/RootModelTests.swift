import Testing

@testable import AtelierGallery

struct RootModelTests {
  @Test func titleNamesTheApp() {
    #expect(RootModel().title == "Atelier Gallery")
  }
}
