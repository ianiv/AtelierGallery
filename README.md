# Atelier Gallery

An iPhone and iPad client for Atelier, the image-generation Mac app. Over Tailscale it lists your Atelier projects, shows a fast-scrolling thumbnail grid, opens images in a zoomable full-screen viewer and shares the full-resolution PNGs.

## Requirements

- Xcode 27.3 or later, iOS 27.0 or later on the device.
- Tailscale on both the Mac and the iPhone or iPad, signed in to the same tailnet.
- Atelier running on the Mac with its gallery API turned on, plus the API's bearer token.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), SwiftLint and jq (`brew install xcodegen swiftlint jq`).

## Building

The Xcode project is generated from `project.yml`:

```sh
xcodegen generate
open AtelierGallery.xcodeproj
```

`Scripts/check.sh` regenerates the project, formats and lints the code, then builds and runs the tests on an iOS 27.2 iPhone simulator.
