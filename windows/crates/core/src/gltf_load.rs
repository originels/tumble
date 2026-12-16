//! glTF 2.0 (.glb, and .gltf with embedded or neighbouring buffers) with the `gltf` crate.
use crate::math::*;
use crate::model::{Material, Mesh, Scene, Texture};
use crate::Error;
use std::path::Path;
use std::sync::Arc;

pub fn load(bytes: &[u8], folder: Option<&Path>) -> Result<Scene, Error> {
    let gltf::Gltf { document, blob } = gltf::Gltf::from_slice(bytes).map_err(|e| Error::Damaged(e.to_string()))?;
    let buffers = gltf::import_buffers(&document, folder, blob).map_err(|e| Error::Damaged(e.to_string()))?;
    // Pictures are a bonus: without them the model still shows, in its plain colours.
    let images = gltf::import_images(&document, folder, &buffers).unwrap_or_default();
    let textures: Vec<Option<Arc<Texture>>> = images.into_iter().map(texture).collect();

    let mut meshes = Vec::new();
    let roots: Vec<gltf::Node> = match document.default_scene().or_else(|| document.scenes().next()) {
        Some(scene) => scene.nodes().collect(),
        None => document.nodes().collect(),
    };
    for node in roots {
        walk(&node, &IDENTITY, &buffers, &textures, &mut meshes, 0);
    }
    Ok(Scene { meshes })
}

fn walk(node: &gltf::Node, parent: &M4, buffers: &[gltf::buffer::Data], textures: &[Option<Arc<Texture>>],
        out: &mut Vec<Mesh>, depth: usize) {
    if depth > 64 {
        return;
    }
    let world = mat_mul(parent, &node.transform().matrix());
    if let Some(mesh) = node.mesh() {
        for primitive in mesh.primitives() {
            if primitive.mode() != gltf::mesh::Mode::Triangles {
                continue;
            }
            let reader = primitive.reader(|b| buffers.get(b.index()).map(|d| &d.0[..]));
            let Some(positions) = reader.read_positions() else { continue };
            let positions: Vec<V3> = positions.map(|p| transform_point(&world, p)).collect();
            let normals = reader.read_normals().map(|n| n.map(|n| transform_normal(&world, n)).collect()).unwrap_or_default();
            let uvs = reader.read_tex_coords(0).map(|t| t.into_f32().collect()).unwrap_or_default();
            let colors = reader.read_colors(0).map(|c| c.into_rgba_f32().collect()).unwrap_or_default();
            let indices = match reader.read_indices() {
                Some(i) => i.into_u32().collect(),
                None => (0..positions.len() as u32).collect(),
            };
            let m = primitive.material();
            let pbr = m.pbr_metallic_roughness();
            let texture = pbr
                .base_color_texture()
                .and_then(|info| textures.get(info.texture().source().index()).cloned().flatten());
            out.push(Mesh {
                positions,
                normals,
                uvs,
                colors,
                indices,
                material: Material {
                    color: pbr.base_color_factor(),
                    metallic: pbr.metallic_factor(),
                    roughness: pbr.roughness_factor(),
                    texture,
                },
            });
        }
    }
    for child in node.children() {
        walk(&child, &world, buffers, textures, out, depth + 1);
    }
}

fn texture(image: gltf::image::Data) -> Option<Arc<Texture>> {
    use gltf::image::Format;
    let (w, h) = (image.width, image.height);
    let pixels: Vec<u8> = match image.format {
        Format::R8G8B8A8 => image.pixels,
        Format::R8G8B8 => image.pixels.chunks(3).flat_map(|c| [c[0], c[1], c[2], 255]).collect(),
        Format::R8G8 => image.pixels.chunks(2).flat_map(|c| [c[0], c[0], c[0], c[1]]).collect(),
        Format::R8 => image.pixels.iter().flat_map(|&c| [c, c, c, 255]).collect(),
        _ => return None,
    };
    (pixels.len() == (w * h * 4) as usize).then(|| Arc::new(Texture { width: w, height: h, pixels }))
}
