import AppKit
import Quartz

/// The space-bar preview: the model in 3D, turning slowly, that you can rotate and zoom.
@objc(PreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let modelView = ModelView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))

    override func loadView() {
        view = modelView
        preferredContentSize = NSSize(width: 800, height: 600)
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        do {
            let content = try ModelContent.load(url)
            modelView.show(content, name: url.lastPathComponent)
            handler(nil)
        } catch {
            handler(error)
        }
    }
}
