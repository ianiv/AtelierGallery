# Atelier Gallery

An iPhone and iPad app for browsing the images and videos you make with [Atelier](https://github.com/ianiv/Atelier), the image-generation app for the Mac. It connects to Atelier on your Mac over Tailscale, so it works at home and away.

- **Projects:** every Atelier project with its cover, image count and last change. The last list stays available while the Mac is out of reach.
- **A fast grid:** a thumbnail grid that pages through projects of thousands of images. Pinch to change the number of columns. Videos show their duration.
- **A zoomable viewer:** swipe between images, pinch or double-tap to zoom, and tap Info for the model, seed, size and date. Zooming in loads the full-resolution original. Videos show their first frame.
- **Star ratings:** rate images from 1 to 5 stars in the viewer or from a grid cell's menu. Ratings are saved to the project on the Mac, as Atelier's History does.
- **Filters:** show images, videos or both, and any mix of ratings (unrated and 1 to 5 stars). A filter applies to every project until you change it or quit the app.
- **Sharing:** Share downloads the full-resolution PNG from the Mac and opens the share sheet, so you can save it to Photos or send it anywhere. Metadata such as the prompt and generation settings is removed by default (Server ▸ Remove Metadata When Sharing). Touch and hold Share to do the opposite for one image.

## Requirements

- An iPhone or iPad with iOS 27 or later.
- A Mac running Atelier 0.30 or later with **Settings ▸ Agents ▸ Gallery App ▸ Gallery app** turned on. Atelier serves the gallery over HTTPS with its Tailscale certificate: see [Gallery app (iPhone)](https://github.com/ianiv/Atelier/blob/main/MCP.md#gallery-app-iphone) in Atelier's documentation.
- Tailscale on the iPhone or iPad, signed in to the same tailnet as the Mac, with MagicDNS and HTTPS certificates turned on for the tailnet.

## Pairing

1. In Atelier on the Mac, open **Settings ▸ Agents ▸ Gallery App** and choose **Show Pairing Code…**.
2. In Atelier Gallery, tap **Scan Pairing Code** and point the camera at the code.

You can also enter the Mac's Tailscale name (like `my-mac.tailnet-name.ts.net`) and the **Gallery Token** from the same settings by hand, or open an `ateliergallery://connect` link. The app checks the connection before saving it and keeps the token in the Keychain. To switch to another Mac or disconnect, tap **Server** on the projects screen and choose **Re-pair** or **Disconnect**. Regenerating the token in Atelier unpairs every device.

## Building

You need Xcode 27.3 or later and a few tools:

```sh
brew install xcodegen swiftlint jq
```

The Xcode project is generated from `project.yml`, so make changes there rather than in Xcode:

```sh
xcodegen generate
open AtelierGallery.xcodeproj
```

The simulator needs no signing setup. To run on a device, sign with your own team: copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (it is not committed) and set your team ID and a bundle ID prefix of your own, since bundle IDs are unique across all teams.

```
DEVELOPMENT_TEAM = ABCDE12345
BUNDLE_ID_PREFIX = com.example
```

## Tests

`Scripts/check.sh` is the quality gate. It regenerates the project, formats and lints the code with swift-format and SwiftLint, builds the UI tests, then builds and runs the unit tests on an iOS 27.2 iPhone simulator:

```sh
Scripts/check.sh
```

It picks an available iPhone simulator on the iOS 27.2 runtime. To use a particular one, for example one nothing else is using, pass its UDID:

```sh
CHECK_SIMULATOR_UDID=<simulator UDID> Scripts/check.sh
```

The UI tests in the `AtelierGalleryUITests` scheme drive the app against the demo server. The gate only builds them; run them from Xcode.

## Demo mode

Debug builds can run without a Mac. Launch with the argument `-AGDemo YES` (in Xcode, Product ▸ Scheme ▸ Edit Scheme ▸ Run ▸ Arguments) and the app pairs with a built-in demo server that serves a few made-up projects, one of 3,000 images, with generated thumbnails and originals. It keeps its own settings and never touches a real pairing.

Other launch arguments shape the demo:

- `-AGDemoScenario <name>`: `offline`, `unauthorized`, `forbidden`, `gallery-off`, `old-api`, `busy`, `busy-original`, `flaky-original`, `slow`, `pages-offline`, `no-rating` or `rating-fails`.
- `-AGDemoLatency <seconds>`: the delay before each response (0.15 by default).
- `-AGDemoOriginalTime <seconds>`: how long an original takes to render and download (2 by default).
- `-AGRoute <route>`: start at `projects`, `connect`, `project:<id>` or `viewer:<id>/<image>`.
- `-AGColumns <n>`: the grid's column count.
- `-AGReset YES`: forget the pairing first.

Debug builds also accept plain HTTP to a loopback address such as `127.0.0.1`, so the simulator can pair with Atelier on the same Mac at `http://127.0.0.1:7862/gallery/v1`.

## License

Atelier Gallery is available under the [MIT License](LICENSE).
