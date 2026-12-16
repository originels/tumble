import AppKit
import SceneKit

/// FBX files (binary and ASCII, any version) through ufbx: meshes, materials, vertex colours
/// and embedded base colour textures.
enum FBXLoader {
    struct Failure: Error, CustomStringConvertible { let description: String }

    /// Past this, a Quick Look thumbnail takes too long: the biggest meshes are left out.
    static let maxTriangles: UInt64 = 4_000_000

    static func scene(at url: URL) throws -> SCNScene {
        var model = tumble_fbx_model()
        var error = [CChar](repeating: 0, count: 256)
        let status = url.withUnsafeFileSystemRepresentation { path in
            tumble_fbx_load(path, maxTriangles, &model, &error, error.count)
        }
        defer { tumble_fbx_free(&model) }
        guard status == 0 else { throw Failure(description: String(cString: error)) }

        let scene = SCNScene()
        let folder = url.deletingLastPathComponent()
        var pictures: [String: NSImage] = [:]
        for i in 0..<Int(model.part_count) {
            let part = model.parts[i]
            let count = Int(part.vertex_count)
            guard count >= 3, let positions = part.positions, let normals = part.normals else { continue }
            var sources = [
                source(positions, count, 3, .vertex),
                source(normals, count, 3, .normal),
            ]
            if let uvs = part.uvs { sources.append(source(uvs, count, 2, .texcoord)) }
            if let colors = part.colors, hasRealColors(colors, count) { sources.append(source(colors, count, 4, .color)) }
            // Each triangle has its own three vertices: the indices simply count up.
            let element = SCNGeometryElement(indices: (0..<UInt32(count - count % 3)).map { $0 }, primitiveType: .triangles)
            let geometry = SCNGeometry(sources: sources, elements: [element])
            geometry.materials = [material(part, folder: folder, cache: &pictures)]
            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        }
        return scene
    }

    private static func source(_ values: UnsafeMutablePointer<Float>, _ count: Int, _ components: Int,
                               _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        let data = Data(bytes: values, count: count * components * MemoryLayout<Float>.size)
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: count, usesFloatComponents: true,
                                 componentsPerVector: components, bytesPerComponent: 4, dataOffset: 0,
                                 dataStride: 4 * components)
    }

    /// Many exporters write plain white vertex colours: those would only wash out the material.
    private static func hasRealColors(_ colors: UnsafeMutablePointer<Float>, _ count: Int) -> Bool {
        for i in stride(from: 0, to: count * 4, by: 4) where colors[i] < 0.99 || colors[i + 1] < 0.99 || colors[i + 2] < 0.99 {
            return true
        }
        return false
    }

    private static func material(_ part: tumble_fbx_part, folder: URL, cache: inout [String: NSImage]) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let c = part.base_color
        func srgb(_ v: Float) -> CGFloat { CGFloat(pow(max(0, min(1, v)), 1 / 2.2)) }
        m.diffuse.contents = NSColor(srgbRed: srgb(c.0), green: srgb(c.1), blue: srgb(c.2), alpha: 1)
        m.metalness.contents = Double(max(0, min(1, part.metalness)))
        m.roughness.contents = Double(max(0.05, min(1, part.roughness)))
        if c.3 < 0.99 { m.transparency = CGFloat(c.3); m.blendMode = .alpha }
        m.isDoubleSided = true

        if let image = picture(part, folder: folder, cache: &cache) {
            m.diffuse.contents = image
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
        }
        return m
    }

    /// The embedded picture, else the file the FBX points to, else one with that name next to the FBX.
    private static func picture(_ part: tumble_fbx_part, folder: URL, cache: inout [String: NSImage]) -> NSImage? {
        if let bytes = part.texture, part.texture_size > 0 {
            let key = "embedded:\(UInt(bitPattern: bytes))"
            if let cached = cache[key] { return cached }
            let image = NSImage(data: Data(bytes: bytes, count: part.texture_size))
            cache[key] = image
            return image
        }
        guard let raw = part.texture_path else { return nil }
        let path = String(cString: raw)
        if let cached = cache[path] { return cached }
        let name = (path.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let candidates = [URL(fileURLWithPath: path), folder.appendingPathComponent(name),
                          folder.appendingPathComponent("textures").appendingPathComponent(name)]
        let image = candidates.lazy.compactMap { NSImage(contentsOf: $0) }.first
        cache[path] = image
        return image
    }
}
