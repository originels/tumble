import AppKit
import UniformTypeIdentifiers

/// The app only exists to carry the two Quick Look extensions. Its window says they are on,
/// and lets you drop a model to look at it.
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!

    static func main() {
        // Tumble --render <model> <out.png> [size]: the thumbnail Finder would show, for tests and scripts.
        let args = CommandLine.arguments
        if args.count >= 4, args[1] == "--render" {
            exit(renderCommand(model: URL(fileURLWithPath: args[2]), out: URL(fileURLWithPath: args[3]),
                               size: Double(args.count > 4 ? args[4] : "") ?? 512))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        let content = DropView(frame: NSRect(x: 0, y: 0, width: 720, height: 520))
        window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Tumble"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Brand.night
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        (window?.contentView as? DropView)?.open(URL(fileURLWithPath: filename))
        return true
    }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Refresh Finder thumbnails", action: #selector(refreshThumbnails), keyEquivalent: "r")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Tumble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    /// Finder keeps old icons: ask Quick Look to forget them.
    @objc private func refreshThumbnails() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        task.arguments = ["-r", "cache"]
        try? task.run()
    }
}

/// Explains what Tumble does, and shows any model dropped on it.
final class DropView: NSView {
    private let model = ModelView(frame: .zero)
    private let intro = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Brand.night.cgColor
        registerForDraggedTypes([.fileURL])

        let title = NSTextField(labelWithString: "Tumble is on")
        title.font = .systemFont(ofSize: 26, weight: .semibold)
        title.textColor = .white
        let body = NSTextField(wrappingLabelWithString:
            "Finder now shows real thumbnails for your 3D files, and the space bar opens a 3D preview you can turn.\n\n" +
            ModelKind.extensions.map { "." + $0 }.joined(separator: "  ") +
            "\n\nDrop a model here to look at it. You can close this window: Tumble keeps working.")
        body.font = .systemFont(ofSize: 13)
        body.textColor = NSColor(white: 1, alpha: 0.6)
        body.alignment = .center
        body.preferredMaxLayoutWidth = 460
        intro.orientation = .vertical
        intro.spacing = 14
        intro.addArrangedSubview(title)
        intro.addArrangedSubview(body)

        model.isHidden = true
        for view in [model, intro] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            model.leadingAnchor.constraint(equalTo: leadingAnchor),
            model.trailingAnchor.constraint(equalTo: trailingAnchor),
            model.topAnchor.constraint(equalTo: topAnchor),
            model.bottomAnchor.constraint(equalTo: bottomAnchor),
            intro.centerXAnchor.constraint(equalTo: centerXAnchor),
            intro.centerYAnchor.constraint(equalTo: centerYAnchor),
            intro.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func open(_ url: URL) {
        intro.isHidden = true
        model.isHidden = false
        window?.title = url.lastPathComponent
        do { model.show(try ModelContent.load(url), name: url.lastPathComponent) }
        catch { model.show(error: error, name: url.lastPathComponent) }
    }

    private func droppedURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        return urls?.first { ModelKind(url: $0) != nil }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedURL(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedURL(sender) else { return false }
        open(url)
        return true
    }
}

private func renderCommand(model: URL, out: URL, size: Double) -> Int32 {
    do {
        let picture: CGImage
        switch try ModelContent.load(model) {
        case .picture(let image): picture = image
        case .scene(let scene, let stats):
            guard let image = Stage.render(scene, size: CGSize(width: size, height: size)) else {
                FileHandle.standardError.write(Data("render failed\n".utf8)); return 1
            }
            print("\(model.lastPathComponent): \(stats.triangles) triangles, \(stats.meshes) meshes")
            picture = image
        }
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else { return 1 }
        CGImageDestinationAddImage(dest, picture, nil)
        return CGImageDestinationFinalize(dest) ? 0 : 1
    } catch {
        FileHandle.standardError.write(Data("\(model.lastPathComponent): \(error)\n".utf8))
        return 2
    }
}
