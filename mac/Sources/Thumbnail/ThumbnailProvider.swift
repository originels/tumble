import AppKit
import QuickLookThumbnailing

/// Finder icons for 3D files: a rendered view of the model, or the picture Blender saved.
@objc(ThumbnailProvider)
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let size = request.maximumSize
        let pixels = CGSize(width: size.width * request.scale, height: size.height * request.scale)
        do {
            let picture: CGImage
            switch try ModelContent.load(request.fileURL) {
            case .picture(let image): picture = image
            case .scene(let scene, _):
                guard let image = Stage.render(scene, size: pixels) else { throw ModelContent.Failure.empty }
                picture = image
            }
            // Keep the picture's proportions inside the size Finder asked for.
            let ratio = CGFloat(picture.width) / CGFloat(max(picture.height, 1))
            let fitted = ratio >= 1
                ? CGSize(width: size.width, height: size.width / ratio)
                : CGSize(width: size.height * ratio, height: size.height)
            handler(QLThumbnailReply(contextSize: fitted) { context in
                context.interpolationQuality = .high
                context.draw(picture, in: CGRect(origin: .zero, size: fitted))
                return true
            }, nil)
        } catch {
            handler(nil, error)
        }
    }
}
