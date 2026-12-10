# GLTFQuickLook

macOS Quick Look support for glTF (`.gltf`) and glTF Binary (`.glb`) files — preview them by pressing Space in Finder, and get rendered thumbnails in Finder/Spotlight.

A modernized rewrite of [magicien/GLTFQuickLook](https://github.com/magicien/GLTFQuickLook), updated for macOS 26. The original was a `.qlgenerator` CFPlugin (Apple deprecated that mechanism); this version is a regular app that ships two App Extensions, which is the supported way to provide Quick Look on current macOS.

![Preview](screenshot.png)
![Preview animated](screenshot2.gif)

## Requirements

- macOS 12 (Monterey) or later. Tested on macOS 26.
- Apple Silicon or Intel.

## Install

### Homebrew

Install from the Open Southeners tap:

```sh
brew install --cask open-southeners/tap/gltfquicklook
```

Or add the tap first:

```sh
brew tap open-southeners/tap
brew install --cask gltfquicklook
```

After installation, launch **GLTFQuickLook** once. macOS registers the embedded Quick Look extensions on first launch; after that you can quit the app, it does not need to keep running.

### Manual

1. Download the latest **`GLTFQuickLook-<version>.dmg`** from the [Open Southeners releases page](https://github.com/open-southeners/GLTFQuickLook/releases/latest).
2. Open the DMG and drag **GLTFQuickLook.app** into the **Applications** folder.
3. Launch **GLTFQuickLook** once. macOS registers the embedded Quick Look extensions on first launch — after that you can quit the app, it does not need to keep running.
4. In Finder, select a `.glb` or `.gltf` file and press **Space**. You should see an interactive 3D preview (drag to orbit, scroll to zoom).

If thumbnails or previews do not refresh immediately, run:

```sh
qlmanage -r && qlmanage -r cache && killall Finder
```

The release build is signed with a Developer ID and notarized by Apple, so Gatekeeper will accept it without any `xattr` workaround.

### Uninstall

If installed with Homebrew:

```sh
brew uninstall --cask gltfquicklook
```

If installed manually, drag `GLTFQuickLook.app` from `/Applications` to the Trash, then run `qlmanage -r`.

## Build from source

Requirements: Xcode 15 or later.

```sh
git clone https://github.com/open-southeners/GLTFQuickLook.git
cd GLTFQuickLook
make install
```

`make install` does a Debug build, copies the resulting `.app` to `~/Applications/GLTFQuickLook.app`, registers the extensions with Launch Services, and refreshes Quick Look. After that, Space-preview a `.glb` to verify.

Other useful targets (`make help` for the full list):

| Target | What it does |
|---|---|
| `make build` | Build only (no install) |
| `make rebuild` | `clean` + `install` |
| `make reinstall` | Wipe the installed copy first, then `install` |
| `make reload` | Re-register the installed bundle and refresh Quick Look (no rebuild) |
| `make uninstall` | Unregister and delete from `~/Applications` |
| `make clean` | `xcodebuild clean` and `rm -rf build/` |

The single dependency is [GLTFKit2](https://github.com/warrenm/GLTFKit2), pulled in via Swift Package Manager — Xcode resolves it automatically on first build.

## Architecture

Three Xcode targets:

- **GLTFQuickLook** (`App/`) — host app the user installs. Exports the `org.khronos.gltf` / `org.khronos.glb` UTIs and embeds the two extensions.
- **GLTFQuickLookExtension** (`PreviewExtension/`) — `QLPreviewingController` providing the in-Finder Quick Look preview pane. Uses `SCNView` with `allowsCameraControl` for orbit/zoom.
- **GLTFQuickLookThumbnail** (`ThumbnailExtension/`) — `QLThumbnailProvider` rendering thumbnails for Finder and Spotlight. Uses a headless `SCNRenderer.snapshot(...)`.

Both extensions share the same loading pipeline: `GLTFAsset.load(...)` → `GLTFSCNSceneSource(asset:)` → `SCNScene` with a framing camera derived from the model's bounding box.

See `CLAUDE.md` for additional architectural notes intended for AI coding assistants.

## Releasing

Releases are built by GitHub Actions. Every push and pull request builds a universal (Apple Silicon + Intel) app and an ad-hoc signed DMG, kept as the run's artifact.

To publish a release:

1. Set `MARKETING_VERSION` in the Xcode project (project-level build settings, Debug and Release) to the new version, e.g. `1.1.0`. The app and both extensions read their version from it.
2. Commit, then push an annotated tag with that exact version (no `v` prefix); its message becomes the release notes:

   ```sh
   git tag -a 1.1.0 -m "What changed in this release"
   git push origin 1.1.0
   ```

The release workflow refuses a tag that doesn't match `MARKETING_VERSION`, signs the app and its extensions with the Developer ID certificate, notarizes and staples `GLTFQuickLook-<version>.dmg`, attaches it to a GitHub release and asks the Homebrew tap to update the cask. A tag with a suffix such as `1.1.0-beta.1` is published as a prerelease and leaves the cask alone.

It needs the `APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID` and `APPLE_NOTARY_KEY_BASE64` secrets and the `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID` variables (an App Store Connect API key for notarization). `make release` still builds a notarized `dist/GLTFQuickLook.dmg` locally (`make notarize-setup` prints the one-time credential setup).

## Credits

This project is a rewrite of [magicien/GLTFQuickLook](https://github.com/magicien/GLTFQuickLook) by [@magicien](https://github.com/magicien), originally released in 2017 under the MIT license. The screenshots above are from the original project. Significant portions of the design and the `.gltf`/`.glb` UTI declarations are inherited from that work — without it this fork would not exist.

3D rendering is provided by [GLTFKit2](https://github.com/warrenm/GLTFKit2) by [Warren Moore](https://github.com/warrenm).

## License

[MIT](LICENSE) — original copyright © 2017 magicien, retained per the license terms.
