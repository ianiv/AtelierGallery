import Foundation
import Testing

@testable import AtelierGallery

struct GalleryFilterTests {
  private func image(rating: Int, isVideo: Bool = false, isDepthMap: Bool = false) -> GalleryImage {
    FakeProject.image(0, rating: rating, isVideo: isVideo, isDepthMap: isDepthMap)
  }

  @Test func anEmptyFilterShowsEverything() {
    let filter = GalleryFilter()
    #expect(!filter.isActive)
    for rating in 0...5 {
      #expect(filter.matches(image(rating: rating)))
      #expect(filter.matches(image(rating: rating, isVideo: true)))
    }
    #expect(filter.summary == "")
    #expect(filter.spokenSummary == "")
  }

  @Test func onlyTheChosenRatingsMatch() {
    let filter = GalleryFilter(ratings: [2, 4])
    #expect(filter.isActive)
    #expect((0...5).filter { filter.matches(image(rating: $0)) } == [2, 4])
  }

  @Test func everyRatingSelectedIsNoRatingFilter() {
    let filter = GalleryFilter(ratings: Set(0...5))
    #expect(!filter.isActive)
    #expect(filter.matches(image(rating: 3)))
    #expect(filter.summary == "")
    let videos = GalleryFilter(ratings: Set(0...5), kind: .videos)
    #expect(videos.summary == "Videos")
    #expect(GalleryFilter(ratings: Set(1...5)).isActive)
    #expect(filter.normalized == GalleryFilter())
    #expect(GalleryFilter(ratings: [4]).normalized == GalleryFilter(ratings: [4]))
  }

  @Test func unratedIsARatingOfItsOwn() {
    let filter = GalleryFilter(ratings: [0])
    #expect(filter.matches(image(rating: 0)))
    #expect(!filter.matches(image(rating: 1)))
  }

  @Test func togglingAddsAndRemovesARating() {
    var filter = GalleryFilter()
    filter.toggle(5)
    filter.toggle(0)
    #expect(filter.ratings == [0, 5])
    filter.toggle(5)
    #expect(filter.ratings == [0])
    filter.toggle(0)
    #expect(!filter.isActive)
  }

  @Test func depthMapsCountAsImages() {
    let images = GalleryFilter(kind: .images)
    let videos = GalleryFilter(kind: .videos)
    #expect(images.isActive)
    #expect(images.matches(image(rating: 0, isDepthMap: true)))
    #expect(!images.matches(image(rating: 0, isVideo: true)))
    #expect(videos.matches(image(rating: 0, isVideo: true)))
    #expect(!videos.matches(image(rating: 0, isDepthMap: true)))
    #expect(!videos.matches(image(rating: 0)))
  }

  @Test func ratingsAndKindMustBothMatch() {
    let filter = GalleryFilter(ratings: [5], kind: .videos)
    #expect(filter.matches(image(rating: 5, isVideo: true)))
    #expect(!filter.matches(image(rating: 5)))
    #expect(!filter.matches(image(rating: 4, isVideo: true)))
  }

  @Test(arguments: [
    (Set([5]), "★5", "5 stars"),
    (Set([1]), "★1", "1 star"),
    (Set([4, 5]), "★4–5", "4 to 5 stars"),
    (Set([1, 2, 3, 4, 5]), "★1–5", "1 to 5 stars"),
    (Set([0]), "Unrated", "unrated"),
    (Set([0, 3, 5]), "Unrated, ★3, ★5", "unrated, 3 stars or 5 stars"),
    (Set([3, 5]), "★3, ★5", "3 stars or 5 stars"),
    (Set([1, 2, 4, 5]), "★1–2, ★4–5", "1 to 2 stars or 4 to 5 stars"),
    (Set([0, 1, 2]), "Unrated, ★1–2", "unrated or 1 to 2 stars"),
  ])
  func ratingSummaries(ratings: Set<Int>, written: String, spoken: String) {
    let filter = GalleryFilter(ratings: ratings)
    #expect(filter.summary == written)
    #expect(filter.spokenSummary == spoken)
  }

  @Test func kindSummaries() {
    #expect(GalleryFilter(kind: .videos).summary == "Videos")
    #expect(GalleryFilter(kind: .images).spokenSummary == "images only")
    let both = GalleryFilter(ratings: [4, 5], kind: .videos)
    #expect(both.summary == "★4–5 · Videos")
    #expect(both.spokenSummary == "4 to 5 stars, videos only")
  }
}
