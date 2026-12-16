// Lays out the rendered icon sizes as one sheet: a row per appearance, sizes left to right.
// Usage: swift sheet.swift <sizes-dir> <output.png>
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let sizesDir = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])

let rows: [(rendition: String, background: CGColor, text: CGColor)] = [
  ("Default", CGColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 1), CGColor(gray: 0.2, alpha: 1)),
  ("Dark", CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1), CGColor(gray: 0.85, alpha: 1)),
  ("TintedDark", CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1), CGColor(gray: 0.85, alpha: 1)),
  ("ClearDark", CGColor(srgbRed: 0.18, green: 0.24, blue: 0.34, alpha: 1), CGColor(gray: 0.9, alpha: 1)),
]
let sizes = [360, 180, 120, 87, 58]
let margin = 48
let gap = 56
let labelHeight = 44
let rowHeight = sizes[0] + labelHeight + margin * 2
let width = margin * 2 + sizes.reduce(0, +) + gap * (sizes.count - 1)
let height = rowHeight * rows.count

let context = CGContext(
  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
  space: CGColorSpace(name: CGColorSpace.sRGB)!,
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func image(_ url: URL) -> CGImage {
  let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
  return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}

func draw(_ text: String, at point: CGPoint, color: CGColor) {
  let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 22, weight: .medium),
    .foregroundColor: NSColor(cgColor: color)!,
  ]
  let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
  context.textPosition = point
  CTLineDraw(line, context)
}

for (index, row) in rows.enumerated() {
  let top = height - rowHeight * index
  context.setFillColor(row.background)
  context.fill(CGRect(x: 0, y: top - rowHeight, width: width, height: rowHeight))
  draw(row.rendition, at: CGPoint(x: margin, y: top - margin - 22), color: row.text)
  var x = margin
  for size in sizes {
    let url = sizesDir.appendingPathComponent("\(row.rendition)-\(size).png")
    let y = top - margin - labelHeight - sizes[0] + (sizes[0] - size) / 2
    context.draw(image(url), in: CGRect(x: x, y: y, width: size, height: size))
    draw("\(size)", at: CGPoint(x: x, y: y - 30), color: row.text)
    x += size + gap
  }
}

let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
