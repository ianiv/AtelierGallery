import Testing

@testable import AtelierGallery

@Suite struct GridSelectionTests {
  private let order = (0..<12).map { ImageID("\($0)") }

  @Test func togglesAndStopsAtTheLimit() {
    let selection = GridSelection()
    selection.begin()
    for id in order.prefix(5) { #expect(selection.toggle(id) == .selected) }
    #expect(selection.toggle(order[5]) == .atLimit)
    #expect(selection.count == 5)
    #expect(!selection.isSelected(order[5]))
    #expect(selection.limitHintCount == 1)
    #expect(selection.toggle(order[0]) == .deselected)
    #expect(selection.toggle(order[5]) == .selected)
    #expect(selection.count == 5)
  }

  @Test func aDragSelectsInGridOrderFromTheAnchorAndStopsAtTheLimit() {
    let selection = GridSelection()
    let hit = selection.applyRange(from: 2, to: 10, in: order, base: [order[0]], mode: .select)
    #expect(hit)
    #expect(selection.selected == Set([order[0], order[2], order[3], order[4], order[5]]))
    let backwards = selection.applyRange(from: 6, to: 4, in: order, base: [], mode: .select)
    #expect(!backwards)
    #expect(selection.selected == Set(order[4...6]))
  }

  @Test func shrinkingADragRestoresTheSelectionBeforeIt() {
    let selection = GridSelection()
    let base: Set<ImageID> = [order[9]]
    selection.applyRange(from: 1, to: 4, in: order, base: base, mode: .select)
    selection.applyRange(from: 1, to: 2, in: order, base: base, mode: .select)
    #expect(selection.selected == Set([order[1], order[2], order[9]]))
  }

  @Test func aDeselectingDragClearsTheRange() {
    let selection = GridSelection()
    let base = Set(order.prefix(5))
    selection.applyRange(from: 3, to: 1, in: order, base: base, mode: .deselect)
    #expect(selection.selected == Set([order[0], order[4]]))
  }

  @Test func aRangeFromTheLastToggledIsCapped() {
    let selection = GridSelection()
    selection.toggle(order[3])
    let hit = selection.selectRange(to: order[11], in: order)
    #expect(hit)
    #expect(selection.selected == Set(order[3...7]))
    #expect(selection.limitHintCount == 1)
  }

  @Test func pruningDropsHiddenItems() {
    let selection = GridSelection()
    for id in order.prefix(3) { selection.toggle(id) }
    selection.prune { $0 != order[1] && $0 != order[2] }
    #expect(selection.selected == [order[0]])
    #expect(selection.lastToggled == nil)
  }

  @Test func endingClearsTheSelection() {
    let selection = GridSelection()
    selection.begin()
    selection.toggle(order[0])
    selection.end()
    #expect(!selection.isSelecting)
    #expect(selection.selected.isEmpty)
  }

  @Test func titles() {
    #expect(GridSelection.title(images: 0, videos: 0) == "Select Items")
    #expect(GridSelection.title(images: 1, videos: 0) == "1 Image Selected")
    #expect(GridSelection.title(images: 3, videos: 0) == "3 Images Selected")
    #expect(GridSelection.title(images: 0, videos: 1) == "1 Video Selected")
    #expect(GridSelection.title(images: 0, videos: 2) == "2 Videos Selected")
    #expect(GridSelection.title(images: 2, videos: 1) == "3 Items Selected")
  }
}
