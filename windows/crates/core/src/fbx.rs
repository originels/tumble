//! FBX through ufbx (MIT / public domain) and the C bridge shared with the Mac app.
use crate::model::{Material, Mesh, Scene, Texture};
use crate::Error;
use std::ffi::{c_char, c_int, c_void, CStr};
use std::path::Path;

#[repr(C)]
struct Part {
    vertex_count: u32,
    positions: *mut f32,
    normals: *mut f32,
    uvs: *mut f32,
    colors: *mut f32,
    base_color: [f32; 4],
    metalness: f32,
    roughness: f32,
    texture: *const u8,
    texture_size: usize,
    texture_path: *const c_char,
}

#[repr(C)]
struct Model {
    part_count: u32,
    parts: *mut Part,
    triangle_count: u64,
    scene: *mut c_void,
}

extern "C" {
    fn tumble_fbx_load_memory(data: *const c_void, size: usize, max_triangles: u64, out: *mut Model,
                              error: *mut c_char, error_size: usize) -> c_int;
    fn tumble_fbx_free(model: *mut Model);
}

const MAX_TRIANGLES: u64 = 3_000_000;

pub fn load(bytes: &[u8], folder: Option<&Path>) -> Result<Scene, Error> {
    let mut model = Model { part_count: 0, parts: std::ptr::null_mut(), triangle_count: 0, scene: std::ptr::null_mut() };
    let mut error = [0 as c_char; 256];
    let status = unsafe {
        tumble_fbx_load_memory(bytes.as_ptr() as *const c_void, bytes.len(), MAX_TRIANGLES, &mut model,
                               error.as_mut_ptr(), error.len())
    };
    if status != 0 {
        let why = unsafe { CStr::from_ptr(error.as_ptr()) }.to_string_lossy().into_owned();
        unsafe { tumble_fbx_free(&mut model) };
        return Err(Error::Damaged(if why.is_empty() { "not an FBX file".into() } else { why }));
    }
    let mut meshes = Vec::new();
    let parts: &[Part] = if model.parts.is_null() { &[] } else { unsafe { std::slice::from_raw_parts(model.parts, model.part_count as usize) } };
    for part in parts {
        let n = part.vertex_count as usize;
        if n < 3 || part.positions.is_null() {
            continue;
        }
        let floats = |p: *mut f32, k: usize| unsafe { std::slice::from_raw_parts(p, n * k) };
        let positions = floats(part.positions, 3).chunks(3).map(|c| [c[0], c[1], c[2]]).collect();
        let normals = if part.normals.is_null() { Vec::new() } else { floats(part.normals, 3).chunks(3).map(|c| [c[0], c[1], c[2]]).collect() };
        let uvs = if part.uvs.is_null() { Vec::new() } else { floats(part.uvs, 2).chunks(2).map(|c| [c[0], c[1]]).collect() };
        let colors = if part.colors.is_null() { Vec::new() } else { floats(part.colors, 4).chunks(4).map(|c| [c[0], c[1], c[2], c[3]]).collect() };

        let mut texture = None;
        if !part.texture.is_null() && part.texture_size > 0 {
            texture = Texture::decode(unsafe { std::slice::from_raw_parts(part.texture, part.texture_size) });
        }
        if texture.is_none() && !part.texture_path.is_null() {
            // A picture beside the file: only when we know where the file is (the command line tool).
            let named = unsafe { CStr::from_ptr(part.texture_path) }.to_string_lossy().replace('\\', "/");
            if let Some(folder) = folder {
                let file_name = named.rsplit('/').next().unwrap_or("").to_string();
                for candidate in [Path::new(&named).to_path_buf(), folder.join(&named), folder.join(&file_name)] {
                    if let Ok(bytes) = std::fs::read(&candidate) {
                        texture = Texture::decode(&bytes);
                        if texture.is_some() {
                            break;
                        }
                    }
                }
            }
        }
        meshes.push(Mesh {
            positions,
            normals,
            uvs,
            colors,
            indices: (0..n as u32).collect(),
            material: Material { color: part.base_color, metallic: part.metalness, roughness: part.roughness, texture },
        });
    }
    unsafe { tumble_fbx_free(&mut model) };
    Ok(Scene { meshes })
}
