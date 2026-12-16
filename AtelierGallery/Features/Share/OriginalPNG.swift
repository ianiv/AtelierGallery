import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// An image's original PNG for sharing. It is fetched through `OriginalStore` only when the share sheet asks for it.
nonisolated struct OriginalPNG: Transferable {
  let image: ImageID
  let project: ProjectID
  let filename: String
  let store: OriginalStore

  init(image: GalleryImage, project: ProjectID, cached: OriginalFile?, store: OriginalStore) {
    self.image = image.id
    self.project = project
    self.filename = cached?.filename ?? Self.provisionalFilename(for: image, in: project)
    self.store = store
  }

  /// The Mac names originals "<project> <step>-<seed>.png" but only says so once one downloads, and the step isn't
  /// listed, so until then this is the closest name.
  static func provisionalFilename(for image: GalleryImage, in project: ProjectID) -> String {
    let name = project.name.map { $0.replacing("/", with: "-").replacing(":", with: "-") } ?? ""
    return name.isEmpty ? "\(image.id.rawValue)-\(image.seed).png" : "\(name) \(image.seed).png"
  }

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .png) { png in
      SentTransferredFile(try await png.store.file(for: png.image, in: png.project).url)
    }
    .suggestedFileName { $0.filename }
  }
}
