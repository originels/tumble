import AppKit
import SceneKit

/// A model you can turn with the mouse, slowly spinning until you touch it.
/// Used by the Quick Look preview (space bar) and by the app window.
final class ModelView: NSView {
    private let sceneView = TurnView()
    private let pictureView = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private var spin: SCNNode?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        sceneView.backgroundColor = .black
        sceneView.touched = { [weak self] in self?.spin?.removeAction(forKey: "spin") }
        sceneView.allowsCameraControl = true
        sceneView.antialiasingMode = .multisampling4X
        sceneView.autoenablesDefaultLighting = false
        pictureView.imageScaling = .scaleProportionallyUpOrDown
        pictureView.isHidden = true

        caption.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        caption.textColor = NSColor(white: 1, alpha: 0.55)

        for view in [sceneView, pictureView, caption] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            sceneView.leadingAnchor.constraint(equalTo: leadingAnchor),
            sceneView.trailingAnchor.constraint(equalTo: trailingAnchor),
            sceneView.topAnchor.constraint(equalTo: topAnchor),
            sceneView.bottomAnchor.constraint(equalTo: bottomAnchor),
            pictureView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            pictureView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            pictureView.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            pictureView.bottomAnchor.constraint(equalTo: caption.topAnchor, constant: -12),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            caption.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ content: ModelContent, name: String) {
        switch content {
        case .picture(let image):
            sceneView.isHidden = true
            pictureView.isHidden = false
            pictureView.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            caption.stringValue = "\(name)  ·  Blender preview"
        case .scene(let scene, let stats):
            pictureView.isHidden = true
            sceneView.isHidden = false
            // Spin a holder, not the model, so the camera keeps its framing.
            let holder = SCNNode()
            for child in scene.rootNode.childNodes { holder.addChildNode(child) }
            scene.rootNode.addChildNode(holder)
            let camera = Stage.dress(scene, aspect: max(bounds.width, 1) / max(bounds.height, 1))
            scene.background.contents = NSColor.black
            if let box = Stage.bounds(of: holder) {
                let center = (box.min + box.max) / 2
                holder.simdPivot = simd_float4x4(translation: center)
                holder.simdPosition = center
            }
            holder.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 14)), forKey: "spin")
            spin = holder
            sceneView.scene = scene
            sceneView.pointOfView = camera
            let triangles = NumberFormatter.localizedString(from: stats.triangles as NSNumber, number: .decimal)
            caption.stringValue = "\(name)  ·  \(triangles) triangles  ·  \(stats.meshes) mesh\(stats.meshes == 1 ? "" : "es")"
        }
    }

    func show(error: Error, name: String) {
        sceneView.isHidden = true
        pictureView.isHidden = true
        caption.stringValue = "\(name)  ·  can’t be shown (\(error))"
    }

}

/// Stops the turntable as soon as the user takes the model in hand.
private final class TurnView: SCNView {
    var touched: (() -> Void)?
    override func mouseDown(with event: NSEvent) { touched?(); super.mouseDown(with: event) }
    override func scrollWheel(with event: NSEvent) { touched?(); super.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { touched?(); super.magnify(with: event) }
}

private extension simd_float4x4 {
    init(translation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t.x, t.y, t.z, 1)
    }
}
