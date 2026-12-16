<div align="center">

<img src="docs/brand/banner.png" alt="Tumble: see your 3D files without opening them" width="860">

Real thumbnails in Finder, and a 3D preview on the space bar, for `.blend`, `.fbx`, `.glb` and `.gltf`.
Free and open source. **[originels.github.io/tumble](https://originels.github.io/tumble)**

<img src="docs/brand/finder.png" alt="Tumble thumbnails of a crate, a gold knot, a white knot and a pebble" width="860">

</div>

---

A folder of 3D files is a wall of grey icons. You open each one in Blender to find the one you want.
Tumble fixes that:

- **Finder thumbnails.** Every `.blend`, `.fbx`, `.glb` and `.gltf` file shows what it holds.
- **Space bar preview.** Select a file and press space: the model turns slowly in 3D. Drag to rotate it, scroll to zoom.
- **Blender files without Blender.** Tumble reads the preview picture Blender saves inside every `.blend` file:
  plain, gzip or zstd, from Blender 2.5 up to Blender 5.
- **Nothing leaves your Mac.** No account, no network, no tracking.

## Install

1. Download `Tumble.dmg` from [Releases](../../releases) and drag **Tumble** to Applications.
2. Open Tumble once. That's it: you can close it, Finder keeps using it.

If old grey icons stay, choose **Tumble ▸ Refresh Finder thumbnails** (⌘R).

## Formats

| Format | Thumbnail | 3D preview |
|---|---|---|
| `.blend` (Blender) | ✅ the picture Blender saved | ✅ that picture, large |
| `.fbx` (binary and ASCII, any version) | ✅ | ✅ meshes, materials, vertex colours, embedded textures |
| `.glb`, `.gltf` | ✅ | ✅ meshes, colours, textures |
| `.obj`, `.stl`, `.ply`, `.dae`, `.abc` | macOS's own | ✅ in the Tumble window |

Textures saved next to a `.fbx` or `.gltf` file, rather than inside it, don't show in Finder:
Quick Look only lets Tumble read the file you selected. The Tumble window shows them.

## Roadmap

- [x] `.fbx` support
- [ ] **Windows**: thumbnails in Explorer and the preview pane, with the same formats
- [ ] Linux thumbnailers
- [ ] Homebrew cask

## Build from source

You need macOS 13 or later and the Xcode command line tools (`xcode-select --install`). Xcode itself is not needed.

```bash
bash scripts/build_mac.sh --install
bash scripts/package_mac.sh          # dist/Tumble.dmg and dist/Tumble.zip
```

This builds `Tumble.app` with its two Quick Look extensions, copies it to `/Applications` and registers it.
Without a Developer ID certificate the app is signed ad hoc, which is fine on the Mac that built it.

Try it on the sample models:

```bash
python3 scripts/make_samples.py            # writes samples/ and tests/fixtures/
bash scripts/test_mac.sh                   # renders every sample and fixture
/Applications/Tumble.app/Contents/MacOS/Tumble --render samples/crate.glb crate.png 512
```

### How it works

- `mac/Sources/Core/BlendThumbnail.swift` walks the blocks at the start of a `.blend` file until it finds
  the `TEST` block, Blender's own thumbnail, and decompresses only what it needs.
- `mac/Sources/Core/GLTFLoader.swift` is a small glTF 2.0 reader built on SceneKit.
- `mac/Sources/Core/FBXLoader.swift` reads FBX files with [ufbx](https://github.com/ufbx/ufbx),
  through the small C bridge in `mac/Vendor/fbx`.
- `mac/Sources/Thumbnail` and `mac/Sources/Preview` are the two Quick Look extensions.

## Brand

The blueprint look, its colours and type are in [`docs/brand`](docs/brand/COLORS.md).
`scripts/brand/make_brand.swift` draws the app icon, the Windows icon, the DMG window and these pictures.

## Contributing

Issues and pull requests are welcome, especially `.blend` or `.glb` files that don't show,
and help with the Windows version.

## License

[MIT](LICENSE). Bundled libraries keep their own licenses: [ufbx](https://github.com/ufbx/ufbx) (MIT or public domain)
in `mac/Vendor/ufbx`, and the zstd decoder (BSD) in `mac/Vendor/zstd`.
