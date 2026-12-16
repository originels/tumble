import AppKit
import Foundation
import SceneKit
import simd

/// A small glTF 2.0 reader (.glb and .gltf) for previews: meshes, node transforms,
/// base colours and base colour textures. Animations, skins and Draco are not read.
enum GLTFLoader {
    enum Failure: Error { case notGLTF, unsupported(String), damaged }

    static func scene(at url: URL) throws -> SCNScene {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let json: [String: Any]
        var binary: Data?
        if data.count >= 12, data.prefix(4) == Data("glTF".utf8) {
            (json, binary) = try readGLB(data)
        } else {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.notGLTF }
            json = object
        }
        var builder = Builder(json: json, binary: binary, folder: url.deletingLastPathComponent())
        return try builder.build()
    }

    private static func readGLB(_ data: Data) throws -> ([String: Any], Data?) {
        func u32(_ at: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        }
        guard u32(4) == 2 else { throw Failure.unsupported("glTF version") }
        var offset = 12
        var json: [String: Any]?
        var binary: Data?
        while offset + 8 <= data.count {
            let length = u32(offset), type = u32(offset + 4)
            let start = data.startIndex + offset + 8
            guard offset + 8 + length <= data.count else { throw Failure.damaged }
            let chunk = data.subdata(in: start..<(start + length))
            if type == 0x4E4F534A { json = try JSONSerialization.jsonObject(with: chunk) as? [String: Any] }   // "JSON"
            else if type == 0x004E4942 { binary = chunk }                                                       // "BIN\0"
            offset += 8 + ((length + 3) & ~3)
        }
        guard let json else { throw Failure.damaged }
        return (json, binary)
    }

    private struct Builder {
        let json: [String: Any]
        let binary: Data?
        let folder: URL
        var buffers: [Int: Data] = [:]
        var materials: [Int: SCNMaterial] = [:]

        init(json: [String: Any], binary: Data?, folder: URL) {
            self.json = json
            self.binary = binary
            self.folder = folder
        }

        func list(_ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }

        mutating func build() throws -> SCNScene {
            let required = json["extensionsRequired"] as? [String] ?? []
            if let missing = required.first(where: { !["KHR_mesh_quantization", "KHR_materials_unlit"].contains($0) }) {
                throw Failure.unsupported(missing)
            }
            let scene = SCNScene()
            let scenes = list("scenes")
            let nodes = list("nodes")
            var roots: [Int]
            if let index = json["scene"] as? Int, index < scenes.count {
                roots = scenes[index]["nodes"] as? [Int] ?? []
            } else if let first = scenes.first {
                roots = first["nodes"] as? [Int] ?? []
            } else {
                // No scene: every node nobody lists as a child is a root.
                let children = Set(nodes.flatMap { $0["children"] as? [Int] ?? [] })
                roots = nodes.indices.filter { !children.contains($0) }
            }
            if roots.isEmpty && nodes.isEmpty {
                // Meshes only, no nodes.
                for index in list("meshes").indices { scene.rootNode.addChildNode(try meshNode(index)) }
            }
            var visited = Set<Int>()
            for index in roots { scene.rootNode.addChildNode(try node(index, visited: &visited)) }
            return scene
        }

        mutating func node(_ index: Int, visited: inout Set<Int>) throws -> SCNNode {
            let nodes = list("nodes")
            guard index < nodes.count, visited.insert(index).inserted else { throw Failure.damaged }
            let info = nodes[index]
            let result = SCNNode()
            if let m = info["matrix"] as? [Double], m.count == 16 {
                let f = m.map(Float.init)
                result.simdTransform = simd_float4x4(columns: (
                    SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]),
                    SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15])))
            } else {
                if let t = info["translation"] as? [Double], t.count == 3 {
                    result.simdPosition = SIMD3(Float(t[0]), Float(t[1]), Float(t[2]))
                }
                if let r = info["rotation"] as? [Double], r.count == 4 {
                    result.simdOrientation = simd_quatf(ix: Float(r[0]), iy: Float(r[1]), iz: Float(r[2]), r: Float(r[3]))
                }
                if let s = info["scale"] as? [Double], s.count == 3 {
                    result.simdScale = SIMD3(Float(s[0]), Float(s[1]), Float(s[2]))
                }
            }
            if let mesh = info["mesh"] as? Int { result.addChildNode(try meshNode(mesh)) }
            for child in info["children"] as? [Int] ?? [] {
                result.addChildNode(try node(child, visited: &visited))
            }
            return result
        }

        mutating func meshNode(_ index: Int) throws -> SCNNode {
            let meshes = list("meshes")
            guard index < meshes.count else { throw Failure.damaged }
            let holder = SCNNode()
            for primitive in meshes[index]["primitives"] as? [[String: Any]] ?? [] {
                if let geometry = try self.geometry(primitive) { holder.addChildNode(SCNNode(geometry: geometry)) }
            }
            return holder
        }

        mutating func geometry(_ primitive: [String: Any]) throws -> SCNGeometry? {
            let mode = primitive["mode"] as? Int ?? 4
            guard [4, 5, 6].contains(mode),
                  let attributes = primitive["attributes"] as? [String: Int],
                  let positionIndex = attributes["POSITION"] else { return nil }
            let positions = try floats(positionIndex)
            guard positions.components == 3, positions.values.count >= 9 else { return nil }
            let count = positions.values.count / 3

            var indices: [UInt32]
            if let i = primitive["indices"] as? Int {
                indices = try self.floats(i).values.map { UInt32(max(0, $0)) }
            } else {
                indices = (0..<UInt32(count)).map { $0 }
            }
            indices = triangles(indices, mode: mode).filter { $0 < count }
            guard indices.count >= 3 else { return nil }
            indices.removeLast(indices.count % 3)

            var sources = [source(positions.values, .vertex, 3)]
            if let n = attributes["NORMAL"], let normals = try? floats(n), normals.components == 3, normals.values.count == count * 3 {
                sources.append(source(normals.values, .normal, 3))
            } else {
                sources.append(source(smoothNormals(positions.values, indices), .normal, 3))
            }
            if let t = attributes["TEXCOORD_0"], let uv = try? floats(t), uv.components == 2, uv.values.count == count * 2 {
                sources.append(source(uv.values, .texcoord, 2))
            }
            if let c = attributes["COLOR_0"], let colors = try? floats(c), colors.components >= 3,
               colors.values.count == count * colors.components {
                sources.append(source(colors.values, .color, colors.components))
            }
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geometry = SCNGeometry(sources: sources, elements: [element])
            geometry.materials = [material(primitive["material"] as? Int)]
            return geometry
        }

        func triangles(_ i: [UInt32], mode: Int) -> [UInt32] {
            guard mode != 4, i.count >= 3 else { return i }
            var out: [UInt32] = []
            out.reserveCapacity((i.count - 2) * 3)
            for k in 2..<i.count {
                if mode == 5 { out += k % 2 == 0 ? [i[k - 2], i[k - 1], i[k]] : [i[k - 1], i[k - 2], i[k]] }
                else { out += [i[0], i[k - 1], i[k]] }
            }
            return out
        }

        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: values.count / components,
                                     usesFloatComponents: true, componentsPerVector: components,
                                     bytesPerComponent: 4, dataOffset: 0, dataStride: 4 * components)
        }

        func smoothNormals(_ p: [Float], _ indices: [UInt32]) -> [Float] {
            var n = [SIMD3<Float>](repeating: .zero, count: p.count / 3)
            func v(_ i: UInt32) -> SIMD3<Float> { let k = Int(i) * 3; return SIMD3(p[k], p[k + 1], p[k + 2]) }
            for t in stride(from: 0, to: indices.count, by: 3) {
                let a = indices[t], b = indices[t + 1], c = indices[t + 2]
                let face = simd_cross(v(b) - v(a), v(c) - v(a))
                n[Int(a)] += face; n[Int(b)] += face; n[Int(c)] += face
            }
            return n.flatMap { let l = simd_length($0); let u = l > 0 ? $0 / l : SIMD3(0, 1, 0); return [u.x, u.y, u.z] }
        }

        mutating func material(_ index: Int?) -> SCNMaterial {
            if let index, let cached = materials[index] { return cached }
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = NSColor(white: 0.8, alpha: 1)
            m.metalness.contents = 0.0
            m.roughness.contents = 0.6
            guard let index, index < list("materials").count else { return m }
            let info = list("materials")[index]
            let pbr = info["pbrMetallicRoughness"] as? [String: Any] ?? [:]
            var alpha: CGFloat = 1
            if let c = pbr["baseColorFactor"] as? [Double], c.count == 4 {
                alpha = c[3]
                m.diffuse.contents = NSColor(srgbRed: pow(c[0], 1 / 2.2), green: pow(c[1], 1 / 2.2), blue: pow(c[2], 1 / 2.2), alpha: 1)
            }
            if let t = pbr["baseColorTexture"] as? [String: Any], let i = t["index"] as? Int, let image = texture(i) {
                m.diffuse.contents = image
                m.diffuse.wrapS = .repeat
                m.diffuse.wrapT = .repeat
            }
            m.metalness.contents = pbr["metallicFactor"] as? Double ?? 1.0
            m.roughness.contents = pbr["roughnessFactor"] as? Double ?? 1.0
            if (info["extensions"] as? [String: Any])?["KHR_materials_unlit"] != nil { m.lightingModel = .constant }
            if info["doubleSided"] as? Bool == true { m.isDoubleSided = true }
            if info["alphaMode"] as? String == "BLEND" { m.transparency = alpha; m.blendMode = .alpha }
            materials[index] = m
            return m
        }

        mutating func texture(_ index: Int) -> NSImage? {
            let textures = list("textures"), images = list("images")
            guard index < textures.count, let source = textures[index]["source"] as? Int, source < images.count else { return nil }
            let image = images[source]
            if let view = image["bufferView"] as? Int, let data = try? bufferView(view) { return NSImage(data: data) }
            if let uri = image["uri"] as? String, let data = load(uri) { return NSImage(data: data) }
            return nil
        }

        func load(_ uri: String) -> Data? {
            if uri.hasPrefix("data:") {
                guard let comma = uri.firstIndex(of: ",") else { return nil }
                return Data(base64Encoded: String(uri[uri.index(after: comma)...]))
            }
            // A neighbouring file: readable from the app, often not from a sandboxed Quick Look extension.
            guard let name = uri.removingPercentEncoding, !name.contains("..") else { return nil }
            return try? Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe)
        }

        mutating func buffer(_ index: Int) throws -> Data {
            if let cached = buffers[index] { return cached }
            let list = self.list("buffers")
            guard index < list.count else { throw Failure.damaged }
            let data: Data
            if let uri = list[index]["uri"] as? String {
                guard let loaded = load(uri) else { throw Failure.unsupported("external buffer") }
                data = loaded
            } else {
                guard let binary else { throw Failure.damaged }
                data = binary
            }
            buffers[index] = data
            return data
        }

        mutating func bufferView(_ index: Int) throws -> Data {
            let views = list("bufferViews")
            guard index < views.count, let b = views[index]["buffer"] as? Int, let length = views[index]["byteLength"] as? Int
            else { throw Failure.damaged }
            let offset = views[index]["byteOffset"] as? Int ?? 0
            let data = try buffer(b)
            guard offset >= 0, length >= 0, offset + length <= data.count else { throw Failure.damaged }
            return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + length))
        }

        /// Any accessor, as floats (normalised integers are scaled to 0...1 or -1...1).
        mutating func floats(_ index: Int) throws -> (values: [Float], components: Int) {
            let accessors = list("accessors")
            guard index < accessors.count else { throw Failure.damaged }
            let a = accessors[index]
            guard let count = a["count"] as? Int, let type = a["type"] as? String,
                  let componentType = a["componentType"] as? Int else { throw Failure.damaged }
            let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16][type] ?? 0
            let size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][componentType] ?? 0
            guard components > 0, size > 0, count >= 0 else { throw Failure.damaged }
            guard let viewIndex = a["bufferView"] as? Int else {
                return ([Float](repeating: 0, count: count * components), components)   // all zeros, by the spec
            }
            let views = list("bufferViews")
            guard viewIndex < views.count else { throw Failure.damaged }
            let stride = views[viewIndex]["byteStride"] as? Int ?? components * size
            let view = try bufferView(viewIndex)
            let start = a["byteOffset"] as? Int ?? 0
            let normalized = a["normalized"] as? Bool ?? false
            guard count == 0 || start + (count - 1) * stride + components * size <= view.count else { throw Failure.damaged }
            var out = [Float](repeating: 0, count: count * components)
            view.withUnsafeBytes { raw in
                for i in 0..<count {
                    let base = start + i * stride
                    for c in 0..<components {
                        let at = base + c * size
                        let value: Float
                        switch componentType {
                        case 5126: value = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                        case 5125: value = Float(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                        case 5123:
                            let v = UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
                            value = normalized ? Float(v) / 65535 : Float(v)
                        case 5122:
                            let v = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: Int16.self))
                            value = normalized ? max(Float(v) / 32767, -1) : Float(v)
                        case 5121: value = normalized ? Float(raw[at]) / 255 : Float(raw[at])
                        default:
                            let v = Int8(bitPattern: raw[at])
                            value = normalized ? max(Float(v) / 127, -1) : Float(v)
                        }
                        out[i * components + c] = value
                    }
                }
            }
            return (out, components)
        }
    }
}
