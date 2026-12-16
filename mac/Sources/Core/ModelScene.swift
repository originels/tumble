import AppKit
import ModelIO
import SceneKit
import SceneKit.ModelIO
import simd

/// The file kinds tumble understands, by extension.
enum ModelKind {
    case blend, gltf, fbx, sceneKit, modelIO

    init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "blend": self = .blend
        case "glb", "gltf": self = .gltf
        case "fbx": self = .fbx
        case "usdz", "usd", "usda", "usdc", "dae", "abc", "scn": self = .sceneKit
        case "obj", "stl", "ply": self = .modelIO
        default: return nil
        }
    }

    static let extensions = ["blend", "fbx", "glb", "gltf", "obj", "stl", "ply", "usdz", "usd", "usda", "usdc", "dae", "abc"]
}

/// What a file holds, ready to look at: a 3D scene, or for .blend files the picture Blender saved.
enum ModelContent {
    case scene(SCNScene, Stats)
    case picture(CGImage)

    struct Stats { var triangles = 0; var meshes = 0 }

    enum Failure: Error { case unknownKind, empty }

    static func load(_ url: URL) throws -> ModelContent {
        guard let kind = ModelKind(url: url) else { throw Failure.unknownKind }
        let loaded: SCNScene
        switch kind {
        case .blend:
            return .picture(try BlendThumbnail.image(at: url))
        case .gltf:
            loaded = try GLTFLoader.scene(at: url)
        case .fbx:
            loaded = try FBXLoader.scene(at: url)
        case .sceneKit:
            loaded = try SCNScene(url: url, options: [.checkConsistency: false, .convertToYUp: true])
        case .modelIO:
            let asset = MDLAsset(url: url)
            // STL files often store zero normals, PLY scans often none: work them out.
            let zUp = ["stl", "ply"].contains(url.pathExtension.lowercased())
            if zUp {
                for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self) {
                    mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.6)
                }
            }
            // STL and PLY files from 3D printing and scanning are usually Z-up.
            loaded = SCNScene(mdlAsset: asset)
            if zUp {
                let holder = SCNNode()
                for child in loaded.rootNode.childNodes { holder.addChildNode(child) }
                holder.simdOrientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
                loaded.rootNode.addChildNode(holder)
            }
        }
        let stats = prepare(loaded, giveMaterial: kind == .modelIO)
        guard stats.triangles > 0 else { throw Failure.empty }
        return .scene(loaded, stats)
    }

    /// Counts what is there, and gives plain grey to meshes without a material.
    private static func prepare(_ scene: SCNScene, giveMaterial: Bool) -> Stats {
        var stats = Stats()
        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            stats.meshes += 1
            for element in geometry.elements where element.primitiveType == .triangles {
                stats.triangles += element.primitiveCount
            }
            let plain = geometry.materials.isEmpty || (giveMaterial && geometry.materials.allSatisfy {
                ($0.diffuse.contents as? NSColor).map { $0.usingColorSpace(.sRGB)?.whiteComponentIfGrey ?? false } ?? false
            })
            if plain {
                let m = SCNMaterial()
                m.lightingModel = .physicallyBased
                m.diffuse.contents = NSColor(srgbRed: 0.78, green: 0.79, blue: 0.82, alpha: 1)
                m.roughness.contents = 0.5
                m.metalness.contents = 0.0
                m.isDoubleSided = true
                geometry.materials = [m]
            }
        }
        return stats
    }
}

private extension NSColor {
    /// ModelIO gives meshes without a material a plain white or grey one: treat it as none.
    var whiteComponentIfGrey: Bool {
        abs(redComponent - greenComponent) < 0.01 && abs(greenComponent - blueComponent) < 0.01
    }
}

/// Lights, camera and framing shared by thumbnails and the preview.
enum Stage {
    /// The corners of every mesh's bounding box, in world space.
    static func corners(of root: SCNNode) -> [SIMD3<Float>] {
        var points: [SIMD3<Float>] = []
        root.enumerateHierarchy { node, _ in
            guard node.geometry != nil else { return }
            let (a, b) = node.boundingBox
            let m = node.simdWorldTransform
            for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] {
                let p = m * SIMD4(Float(x), Float(y), Float(z), 1)
                if p.x.isFinite && p.y.isFinite && p.z.isFinite { points.append(SIMD3(p.x, p.y, p.z)) }
            } } }
        }
        return points
    }

    /// The bounds of every mesh, in world space.
    static func bounds(of root: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let points = corners(of: root)
        guard let first = points.first else { return nil }
        return points.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }

    /// Adds soft studio lights and a three-quarter camera that fits the model. Returns the camera node.
    @discardableResult
    static func dress(_ scene: SCNScene, aspect: CGFloat = 1) -> SCNNode {
        let points = corners(of: scene.rootNode)
        let box = bounds(of: scene.rootNode) ?? (SIMD3(-1, -1, -1), SIMD3(1, 1, 1))
        let center = (box.min + box.max) / 2
        let radius = max(simd_length(box.max - box.min) / 2, 1e-4)

        scene.lightingEnvironment.contents = studioEnvironment()
        scene.lightingEnvironment.intensity = 1.4
        scene.background.contents = NSColor.clear

        let key = SCNNode()
        key.light = SCNLight()
        key.light!.type = .directional
        key.light!.intensity = 900
        key.light!.color = NSColor(white: 1, alpha: 1)
        key.simdOrientation = simd_quatf(angle: -0.9, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: 0.6, axis: SIMD3(0, 1, 0))
        scene.rootNode.addChildNode(key)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = Double(radius) * 0.01
        camera.zFar = Double(radius) * 100
        camera.wantsHDR = false
        // Fit the box corners themselves, not a sphere around them: flat models fill the picture too.
        let tanV = tan(Float(camera.fieldOfView) * .pi / 360)
        let tanH = tanV * Float(aspect)
        let direction = simd_normalize(SIMD3<Float>(0.9, 0.55, 1.2))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), direction))
        let up = simd_cross(direction, right)
        var distance: Float = 0
        for p in points.isEmpty ? [box.min, box.max] : points {
            let d = p - center
            let toward = simd_dot(d, direction)
            distance = max(distance, toward + abs(simd_dot(d, right)) / tanH, toward + abs(simd_dot(d, up)) / tanV)
        }
        distance = max(distance * 1.08, radius * 0.1)
        let node = SCNNode()
        node.camera = camera
        node.simdPosition = center + direction * distance
        node.simdLook(at: center)
        scene.rootNode.addChildNode(node)
        return node
    }

    /// A soft grey studio: bright above, darker below, used for reflections and fill light.
    static func studioEnvironment() -> NSImage {
        let size = NSSize(width: 256, height: 128)
        return NSImage(size: size, flipped: false) { rect in
            let gradient = NSGradient(colors: [NSColor(white: 0.18, alpha: 1), NSColor(white: 0.55, alpha: 1),
                                               NSColor(white: 1.0, alpha: 1)],
                                      atLocations: [0, 0.5, 1], colorSpace: .sRGB)
            gradient?.draw(in: rect, angle: 90)
            return true
        }
    }

    /// Renders the scene to a picture with a transparent background.
    static func render(_ scene: SCNScene, size: CGSize) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = dress(scene, aspect: size.width / max(size.height, 1))
        renderer.autoenablesDefaultLighting = false
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
