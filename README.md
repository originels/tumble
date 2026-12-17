<div align="center">

<img src="docs/brand/banner.png" alt="Tumble: see your 3D files without opening them" width="860">

**For Mac:** real thumbnails in Finder, and a 3D preview you spin with the space bar,
for `.blend`, `.fbx`, `.glb` and `.gltf`.
**Also on Windows (beta):** Explorer thumbnails, plus `.obj`, `.stl` and `.ply`.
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
- **Windows too (beta).** Explorer thumbnails for `.blend`, `.fbx`, `.glb`, `.gltf`, `.obj`, `.stl` and `.ply`
  on Windows 10 and 11, installed for your account only, no administrator rights.

## Install

### Mac

1. Download `Tumble.dmg` from [Releases](../../releases) and drag **Tumble** to Applications.
2. Open Tumble once. That's it: you can close it, Finder keeps using it.

Or with [Homebrew](https://brew.sh):

```sh
brew tap originels/tumble https://github.com/originels/tumble
brew trust originels/tumble   # Homebrew 7 and later ask you to trust a tap once
brew install --cask originels/tumble/tumble
```

If old grey icons stay, choose **Tumble ▸ Refresh Finder thumbnails** (⌘R).

**First launch.** Tumble isn't notarized by Apple yet, so the first time macOS says it can't check it.
Open **System Settings ▸ Privacy & Security**, scroll down and click **Open Anyway** next to Tumble,
then open it again. This is needed only once.

### Windows 10 and 11 (beta)

1. Download `Tumble-windows.zip` from [Releases](../../releases).
   Right-click it ▸ **Properties**, tick **Unblock** at the bottom if it's there, then unzip it.
2. Right-click `install.ps1` ▸ **Run with PowerShell**. It installs for you only: no administrator rights.
   If the window closes at once, run it from PowerShell instead:
   `powershell -ExecutionPolicy Bypass -File .\install.ps1`
3. Open a folder of models and pick **View ▸ Large icons**.

The Windows version is new and checked on every change by an automatic test on Windows,
not yet on many real PCs: if a file shows no thumbnail, please [open an issue](../../issues).
Tumble isn't signed yet, so Windows or your antivirus may warn you about it the first time.

`uninstall.ps1` removes it. Explorer thumbnails cover `.blend`, `.fbx`, `.glb`, `.gltf`, `.obj`, `.stl` and `.ply`.

## Formats

| Format | Thumbnail | 3D preview |
|---|---|---|
| `.blend` (Blender) | ✅ the picture Blender saved | ✅ that picture, large |
| `.fbx` (binary and ASCII, any version) | ✅ | ✅ meshes, materials, vertex colours, embedded textures |
| `.glb`, `.gltf` | ✅ | ✅ meshes, colours, textures |
| `.obj`, `.stl`, `.ply`, `.dae`, `.abc` | macOS's own (Tumble's on Windows, except `.dae`, `.abc`) | ✅ in the Tumble window |

Textures saved next to a `.fbx` or `.gltf` file, rather than inside it, don't show in Finder:
Quick Look only lets Tumble read the file you selected. The Tumble window shows them.

## Roadmap

- [x] `.fbx` support
- [x] **Windows**: thumbnails in Explorer
- [ ] Windows: a 3D preview in Explorer's preview pane, and a real installer
- [ ] Linux thumbnailers
- [x] Homebrew cask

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

### Windows

The Windows version is in Rust, in `windows/`: you need [Rust](https://rustup.rs) and the Visual Studio C++ build tools.

```powershell
cd windows
cargo build --release
scripts\test.ps1                                           # renders, registers, asks Explorer
target\release\tumble.exe render ..\samples\crate.glb crate.png 512
```

Every push builds and tests it on GitHub's Windows machines (`.github/workflows/windows.yml`):
the ready zip and the pictures it drew are attached to each run.

### How it works

- `mac/Sources/Core/BlendThumbnail.swift` walks the blocks at the start of a `.blend` file until it finds
  the `TEST` block, Blender's own thumbnail, and decompresses only what it needs.
- `mac/Sources/Core/GLTFLoader.swift` is a small glTF 2.0 reader built on SceneKit.
- `mac/Sources/Core/FBXLoader.swift` reads FBX files with [ufbx](https://github.com/ufbx/ufbx),
  through the small C bridge in `mac/Vendor/fbx`.
- `mac/Sources/Thumbnail` and `mac/Sources/Preview` are the two Quick Look extensions.
- `windows/crates/core` reads the same files (the `.blend` reader is a port, ufbx is shared) and draws them
  with a small software renderer: no GPU, so it works inside Explorer's thumbnail process.
- `windows/crates/shell` is the Explorer extension, an `IThumbnailProvider` COM DLL registered per user.

## Brand

The blueprint look, its colours and type are in [`docs/brand`](docs/brand/COLORS.md).
`scripts/brand/make_brand.swift` draws the app icon, the Windows icon, the DMG window and these pictures.

## Questions

**How do I see `.blend` thumbnails in Finder or Windows Explorer?**
Install Tumble. It reads the preview picture Blender saves inside each `.blend` file, so Blender doesn't need to be installed.

**Can I preview an FBX or glTF model on a Mac without opening Blender?**
Yes: select the file in Finder and press the space bar. Quick Look shows the model in 3D.

**Does Tumble replace Blender's own thumbnailer on Windows?**
Blender's thumbnailer only covers `.blend` files and comes with a Blender install. Tumble covers `.blend`, `.fbx`, `.glb`, `.gltf`, `.obj`, `.stl` and `.ply`, without Blender.

## Contributing

Issues and pull requests are welcome, especially `.blend` or `.glb` files that don't show,
on either system.

## License

[MIT](LICENSE). Bundled libraries keep their own licenses: [ufbx](https://github.com/ufbx/ufbx) (MIT or public domain)
in `mac/Vendor/ufbx`, and the zstd decoder (BSD) in `mac/Vendor/zstd`.
