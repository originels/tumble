//! Tumble's core for Windows: reads 3D files and draws a thumbnail, with no GPU and no window.
//! The Explorer extension (crates/shell) and the command line tool (crates/cli) both use it.
mod blend;
mod fbx;
mod gltf_load;
mod math;
mod model;
mod render;
mod simple;

pub use model::{Material, Mesh, Rgba, Scene, Texture};
pub use render::render;

use std::io::Read;
use std::path::Path;

#[derive(Debug)]
pub enum Error {
    /// The extension is not one Tumble reads.
    Unsupported,
    /// A .blend file saved without a preview picture.
    NoThumbnail,
    /// The file is not what its extension says, or is cut short.
    Damaged(String),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Unsupported => write!(f, "not a file type Tumble reads"),
            Error::NoThumbnail => write!(f, "this .blend file was saved without a preview picture"),
            Error::Damaged(why) => write!(f, "could not read the file: {why}"),
        }
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Error::Damaged(e.to_string())
    }
}

/// Extensions Tumble draws, lower case, without the dot.
pub const EXTENSIONS: &[&str] = &["blend", "fbx", "glb", "gltf", "obj", "stl", "ply"];

/// What a file holds: a ready picture (.blend), or a scene to draw.
pub enum Content {
    Picture(Rgba),
    Scene(Scene),
}

/// Files larger than this are not read for a thumbnail.
const MAX_FILE: u64 = 1 << 30;

/// Reads a file of the given extension from `reader`. `folder` is where the file lives, when known:
/// it lets a .gltf or .obj find the pictures and buffers stored beside it.
pub fn load(extension: &str, reader: &mut dyn Read, folder: Option<&Path>) -> Result<Content, Error> {
    let extension = extension.trim_start_matches('.').to_ascii_lowercase();
    if extension == "blend" {
        // Only the start of a .blend is read, even when it is hundreds of megabytes.
        return blend::thumbnail(reader).map(Content::Picture);
    }
    if !EXTENSIONS.contains(&extension.as_str()) {
        return Err(Error::Unsupported);
    }
    let mut bytes = Vec::new();
    reader.take(MAX_FILE).read_to_end(&mut bytes)?;
    let mut scene = match extension.as_str() {
        "fbx" => fbx::load(&bytes, folder)?,
        "glb" | "gltf" => gltf_load::load(&bytes, folder)?,
        "obj" => simple::obj(&bytes)?,
        "stl" => simple::stl(&bytes)?,
        "ply" => simple::ply(&bytes)?,
        _ => return Err(Error::Unsupported),
    };
    scene.meshes.retain(|m| m.indices.len() >= 3);
    if scene.meshes.is_empty() {
        return Err(Error::Damaged("no triangles in the file".into()));
    }
    for mesh in &mut scene.meshes {
        mesh.prepare();
    }
    Ok(Content::Scene(scene))
}

/// A `size`×`size` picture of the file (smaller for a small .blend preview), straight RGBA.
pub fn thumbnail(extension: &str, reader: &mut dyn Read, folder: Option<&Path>, size: u32) -> Result<Rgba, Error> {
    Ok(match load(extension, reader, folder)? {
        Content::Picture(picture) => picture.fit(size),
        Content::Scene(scene) => render(&scene, size),
    })
}

/// Same, for a file on disk.
pub fn thumbnail_of(path: &Path, size: u32) -> Result<Rgba, Error> {
    let extension = path.extension().and_then(|e| e.to_str()).unwrap_or("");
    let mut file = std::io::BufReader::new(std::fs::File::open(path)?);
    thumbnail(extension, &mut file, path.parent(), size)
}
