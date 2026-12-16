//! The plain formats: OBJ, STL (binary and text) and PLY (text and binary).
use crate::math::V3;
use crate::model::{Material, Mesh, Scene};
use crate::Error;
use std::collections::HashMap;

fn damaged(why: &str) -> Error {
    Error::Damaged(why.into())
}

/// Plain grey-white, like clay.
fn clay() -> Material {
    Material { color: [0.82, 0.82, 0.84, 1.0], metallic: 0.0, roughness: 0.45, texture: None }
}

/// STL and PLY files are usually Z up; the camera wants Y up.
fn z_up(p: V3) -> V3 {
    [p[0], p[2], -p[1]]
}

pub fn obj(bytes: &[u8]) -> Result<Scene, Error> {
    let text = String::from_utf8_lossy(bytes);
    let (mut v, mut vt, mut vn): (Vec<V3>, Vec<[f32; 2]>, Vec<V3>) = (Vec::new(), Vec::new(), Vec::new());
    let mut mesh = Mesh { material: clay(), ..Default::default() };
    let mut corners: HashMap<(usize, usize, usize), u32> = HashMap::new();
    let mut any_uv = true;
    let mut any_normal = true;
    let floats = |parts: &mut std::str::SplitWhitespace, n: usize| -> Vec<f32> {
        parts.take(n).map(|s| s.parse::<f32>().unwrap_or(0.0)).collect()
    };
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        match parts.next() {
            Some("v") => {
                let f = floats(&mut parts, 3);
                if f.len() == 3 {
                    v.push([f[0], f[1], f[2]]);
                }
            }
            Some("vt") => {
                let f = floats(&mut parts, 2);
                vt.push([*f.first().unwrap_or(&0.0), 1.0 - *f.get(1).unwrap_or(&0.0)]);
            }
            Some("vn") => {
                let f = floats(&mut parts, 3);
                if f.len() == 3 {
                    vn.push([f[0], f[1], f[2]]);
                }
            }
            Some("f") => {
                let resolve = |s: &str, n: usize| -> Option<usize> {
                    let i: i64 = s.parse().ok()?;
                    let k = if i < 0 { n as i64 + i } else { i - 1 };
                    (k >= 0 && (k as usize) < n).then_some(k as usize)
                };
                let mut face = Vec::new();
                for token in parts {
                    let mut it = token.split('/');
                    let Some(p) = it.next().and_then(|s| resolve(s, v.len())) else { continue };
                    let t = it.next().and_then(|s| resolve(s, vt.len()));
                    let n = it.next().and_then(|s| resolve(s, vn.len()));
                    any_uv &= t.is_some();
                    any_normal &= n.is_some();
                    let key = (p, t.map_or(usize::MAX, |x| x), n.map_or(usize::MAX, |x| x));
                    let next = mesh.positions.len() as u32;
                    let index = *corners.entry(key).or_insert_with(|| {
                        mesh.positions.push(v[p]);
                        mesh.uvs.push(t.map_or([0.0, 0.0], |t| vt[t]));
                        mesh.normals.push(n.map_or([0.0, 1.0, 0.0], |n| vn[n]));
                        next
                    });
                    face.push(index);
                }
                for k in 1..face.len().saturating_sub(1) {
                    mesh.indices.extend_from_slice(&[face[0], face[k], face[k + 1]]);
                }
            }
            _ => {}
        }
    }
    if !any_uv {
        mesh.uvs.clear();
    }
    if !any_normal {
        mesh.normals.clear();
    }
    if mesh.indices.is_empty() {
        return Err(damaged("no faces in the OBJ file"));
    }
    Ok(Scene { meshes: vec![mesh] })
}

pub fn stl(bytes: &[u8]) -> Result<Scene, Error> {
    let mut mesh = Mesh { material: clay(), ..Default::default() };
    let binary_count = (bytes.len() >= 84).then(|| u32::from_le_bytes(bytes[80..84].try_into().unwrap()) as usize);
    if let Some(count) = binary_count.filter(|&c| 84 + c * 50 == bytes.len()) {
        for t in 0..count {
            let at = 84 + t * 50 + 12;
            for k in 0..3 {
                let f = |i: usize| f32::from_le_bytes(bytes[at + k * 12 + i * 4..at + k * 12 + i * 4 + 4].try_into().unwrap());
                mesh.positions.push(z_up([f(0), f(1), f(2)]));
            }
        }
    } else {
        let text = String::from_utf8_lossy(bytes);
        if !text.trim_start().starts_with("solid") {
            return Err(damaged("not an STL file"));
        }
        for line in text.lines() {
            let mut parts = line.split_whitespace();
            if parts.next() == Some("vertex") {
                let f: Vec<f32> = parts.take(3).map(|s| s.parse().unwrap_or(0.0)).collect();
                if f.len() == 3 {
                    mesh.positions.push(z_up([f[0], f[1], f[2]]));
                }
            }
        }
        mesh.positions.truncate(mesh.positions.len() / 3 * 3);
    }
    mesh.indices = (0..mesh.positions.len() as u32).collect();
    Ok(Scene { meshes: vec![mesh] })
}

#[derive(Clone, Copy, PartialEq)]
enum Format {
    Ascii,
    Little,
    Big,
}

#[derive(Clone)]
struct Property {
    name: String,
    kind: String,
    /// For lists: the type of the count.
    count_kind: Option<String>,
}

struct Element {
    name: String,
    count: usize,
    properties: Vec<Property>,
}

fn type_size(kind: &str) -> Option<usize> {
    Some(match kind {
        "char" | "uchar" | "int8" | "uint8" => 1,
        "short" | "ushort" | "int16" | "uint16" => 2,
        "int" | "uint" | "int32" | "uint32" | "float" | "float32" => 4,
        "double" | "float64" => 8,
        _ => return None,
    })
}

struct Cursor<'a> {
    bytes: &'a [u8],
    at: usize,
    format: Format,
    words: std::iter::Peekable<std::str::SplitAsciiWhitespace<'a>>,
}

impl Cursor<'_> {
    fn value(&mut self, kind: &str) -> Result<f64, Error> {
        if self.format == Format::Ascii {
            let word = self.words.next().ok_or_else(|| damaged("PLY file cut short"))?;
            return word.parse::<f64>().map_err(|_| damaged("bad number in PLY file"));
        }
        let size = type_size(kind).ok_or_else(|| damaged("unknown PLY type"))?;
        let raw = self.bytes.get(self.at..self.at + size).ok_or_else(|| damaged("PLY file cut short"))?;
        self.at += size;
        let mut b = [0u8; 8];
        b[..size].copy_from_slice(raw);
        if self.format == Format::Big {
            b[..size].reverse();
        }
        Ok(match kind {
            "char" | "int8" => b[0] as i8 as f64,
            "uchar" | "uint8" => b[0] as f64,
            "short" | "int16" => i16::from_le_bytes([b[0], b[1]]) as f64,
            "ushort" | "uint16" => u16::from_le_bytes([b[0], b[1]]) as f64,
            "int" | "int32" => i32::from_le_bytes(b[..4].try_into().unwrap()) as f64,
            "uint" | "uint32" => u32::from_le_bytes(b[..4].try_into().unwrap()) as f64,
            "float" | "float32" => f32::from_le_bytes(b[..4].try_into().unwrap()) as f64,
            _ => f64::from_le_bytes(b),
        })
    }
}

pub fn ply(bytes: &[u8]) -> Result<Scene, Error> {
    let end = bytes.windows(10).position(|w| w == b"end_header").ok_or_else(|| damaged("not a PLY file"))?;
    let header = String::from_utf8_lossy(&bytes[..end]);
    if !header.starts_with("ply") {
        return Err(damaged("not a PLY file"));
    }
    let mut body = end + 10;
    while body < bytes.len() && (bytes[body] == b'\r' || bytes[body] == b'\n') {
        body += 1;
        if bytes[body - 1] == b'\n' {
            break;
        }
    }
    let mut format = Format::Ascii;
    let mut elements: Vec<Element> = Vec::new();
    for line in header.lines() {
        let words: Vec<&str> = line.split_whitespace().collect();
        match words.as_slice() {
            ["format", "ascii", ..] => format = Format::Ascii,
            ["format", "binary_little_endian", ..] => format = Format::Little,
            ["format", "binary_big_endian", ..] => format = Format::Big,
            ["element", name, count] => elements.push(Element { name: name.to_string(), count: count.parse().unwrap_or(0), properties: Vec::new() }),
            ["property", "list", count_kind, kind, name] => {
                if let Some(e) = elements.last_mut() {
                    e.properties.push(Property { name: name.to_string(), kind: kind.to_string(), count_kind: Some(count_kind.to_string()) });
                }
            }
            ["property", kind, name] => {
                if let Some(e) = elements.last_mut() {
                    e.properties.push(Property { name: name.to_string(), kind: kind.to_string(), count_kind: None });
                }
            }
            _ => {}
        }
    }
    let text = if format == Format::Ascii { std::str::from_utf8(&bytes[body..]).unwrap_or("") } else { "" };
    let mut cursor = Cursor { bytes, at: body, format, words: text.split_ascii_whitespace().peekable() };
    let mut mesh = Mesh { material: clay(), ..Default::default() };
    let mut colors = Vec::new();
    for element in &elements {
        for _ in 0..element.count {
            let mut position = [0f32; 3];
            let mut color = [1f32, 1.0, 1.0, 1.0];
            let mut has_color = false;
            for p in &element.properties {
                if let Some(count_kind) = &p.count_kind {
                    let n = cursor.value(count_kind)? as usize;
                    let mut list = Vec::with_capacity(n);
                    for _ in 0..n {
                        list.push(cursor.value(&p.kind)? as u32);
                    }
                    if element.name == "face" && (p.name == "vertex_indices" || p.name == "vertex_index") {
                        for k in 1..n.saturating_sub(1) {
                            mesh.indices.extend_from_slice(&[list[0], list[k], list[k + 1]]);
                        }
                    }
                    continue;
                }
                let value = cursor.value(&p.kind)?;
                if element.name != "vertex" {
                    continue;
                }
                let unit = if matches!(p.kind.as_str(), "uchar" | "uint8") { value / 255.0 } else { value };
                match p.name.as_str() {
                    "x" => position[0] = value as f32,
                    "y" => position[1] = value as f32,
                    "z" => position[2] = value as f32,
                    "red" => { color[0] = crate::model::srgb_to_linear(unit as f32); has_color = true }
                    "green" => { color[1] = crate::model::srgb_to_linear(unit as f32); has_color = true }
                    "blue" => { color[2] = crate::model::srgb_to_linear(unit as f32); has_color = true }
                    _ => {}
                }
            }
            if element.name == "vertex" {
                mesh.positions.push(z_up(position));
                if has_color {
                    colors.push(color);
                }
            }
        }
    }
    if colors.len() == mesh.positions.len() {
        mesh.colors = colors;
    }
    Ok(Scene { meshes: vec![mesh] })
}
