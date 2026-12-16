use crate::math::*;
use std::collections::HashMap;
use std::sync::Arc;

/// A picture in straight (not premultiplied) RGBA, top row first.
#[derive(Clone)]
pub struct Rgba {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Rgba {
    pub fn transparent(width: u32, height: u32) -> Rgba {
        Rgba { width, height, pixels: vec![0; (width * height * 4) as usize] }
    }

    /// Shrinks the picture so its longer side is at most `size`, averaging the pixels it covers.
    /// Never enlarges it.
    pub fn fit(self, size: u32) -> Rgba {
        let longest = self.width.max(self.height);
        if longest <= size || size == 0 {
            return self;
        }
        let scale = size as f32 / longest as f32;
        let (w, h) = (((self.width as f32 * scale).round() as u32).max(1), ((self.height as f32 * scale).round() as u32).max(1));
        let mut out = Rgba::transparent(w, h);
        for y in 0..h {
            let y0 = (y as f32 / scale) as u32;
            let y1 = (((y + 1) as f32 / scale).ceil() as u32).min(self.height).max(y0 + 1);
            for x in 0..w {
                let x0 = (x as f32 / scale) as u32;
                let x1 = (((x + 1) as f32 / scale).ceil() as u32).min(self.width).max(x0 + 1);
                let mut sum = [0f32; 4];
                let mut n = 0f32;
                for sy in y0..y1 {
                    for sx in x0..x1 {
                        let i = ((sy * self.width + sx) * 4) as usize;
                        let a = self.pixels[i + 3] as f32;
                        for k in 0..3 {
                            sum[k] += self.pixels[i + k] as f32 * a;
                        }
                        sum[3] += a;
                        n += 1.0;
                    }
                }
                let o = ((y * w + x) * 4) as usize;
                if sum[3] > 0.0 {
                    for k in 0..3 {
                        out.pixels[o + k] = (sum[k] / sum[3]).round().clamp(0.0, 255.0) as u8;
                    }
                }
                out.pixels[o + 3] = (sum[3] / n).round().clamp(0.0, 255.0) as u8;
            }
        }
        out
    }
}

/// A base colour picture, sRGB bytes, RGBA, top row first.
pub struct Texture {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Texture {
    /// Decodes a png or jpeg, shrinking very large ones: a thumbnail never needs 8K textures.
    pub fn decode(bytes: &[u8]) -> Option<Arc<Texture>> {
        let image = image::load_from_memory(bytes).ok()?;
        let image = if image.width().max(image.height()) > 1024 { image.thumbnail(1024, 1024) } else { image };
        let rgba = image.to_rgba8();
        Some(Arc::new(Texture { width: rgba.width(), height: rgba.height(), pixels: rgba.into_raw() }))
    }

    /// Bilinear sample, repeating, in linear light. `v` = 0 is the top row.
    pub fn sample(&self, u: f32, v: f32) -> [f32; 4] {
        if self.width == 0 || self.height == 0 {
            return [1.0; 4];
        }
        let x = (u - u.floor()) * self.width as f32 - 0.5;
        let y = (v - v.floor()) * self.height as f32 - 0.5;
        let (x0, y0) = (x.floor(), y.floor());
        let (fx, fy) = (x - x0, y - y0);
        let wrap = |i: i64, n: u32| i.rem_euclid(n as i64) as u32;
        let mut out = [0f32; 4];
        for (dx, dy, weight) in [(0, 0, (1.0 - fx) * (1.0 - fy)), (1, 0, fx * (1.0 - fy)), (0, 1, (1.0 - fx) * fy), (1, 1, fx * fy)] {
            let px = wrap(x0 as i64 + dx, self.width);
            let py = wrap(y0 as i64 + dy, self.height);
            let i = ((py * self.width + px) * 4) as usize;
            for k in 0..3 {
                out[k] += SRGB_TO_LINEAR[self.pixels[i + k] as usize] * weight;
            }
            out[3] += self.pixels[i + 3] as f32 / 255.0 * weight;
        }
        out
    }
}

static SRGB_TO_LINEAR: std::sync::LazyLock<[f32; 256]> = std::sync::LazyLock::new(|| {
    let mut table = [0f32; 256];
    for (i, v) in table.iter_mut().enumerate() {
        *v = srgb_to_linear(i as f32 / 255.0);
    }
    table
});

pub fn srgb_to_linear(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

pub fn linear_to_srgb(c: f32) -> f32 {
    let c = c.clamp(0.0, 1.0);
    if c <= 0.0031308 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
}

#[derive(Clone)]
pub struct Material {
    /// Linear RGBA.
    pub color: [f32; 4],
    pub metallic: f32,
    pub roughness: f32,
    pub texture: Option<Arc<Texture>>,
}

impl Default for Material {
    fn default() -> Self {
        Material { color: [0.8, 0.8, 0.8, 1.0], metallic: 0.0, roughness: 0.5, texture: None }
    }
}

/// Triangles in world space, Y up. `normals`, `uvs` and `colors` are empty or one per position.
#[derive(Clone, Default)]
pub struct Mesh {
    pub positions: Vec<V3>,
    pub normals: Vec<V3>,
    pub uvs: Vec<[f32; 2]>,
    pub colors: Vec<[f32; 4]>,
    pub indices: Vec<u32>,
    pub material: Material,
}

pub struct Scene {
    pub meshes: Vec<Mesh>,
}

impl Scene {
    pub fn triangle_count(&self) -> usize {
        self.meshes.iter().map(|m| m.indices.len() / 3).sum()
    }
}

impl Mesh {
    /// Drops bad indices and partial attributes, and adds normals when the file has none.
    pub fn prepare(&mut self) {
        let n = self.positions.len() as u32;
        let whole = self.indices.len() / 3 * 3;
        self.indices.truncate(whole);
        if self.indices.iter().any(|&i| i >= n) {
            let mut kept = Vec::with_capacity(self.indices.len());
            for t in self.indices.chunks(3) {
                if t.iter().all(|&i| i < n) {
                    kept.extend_from_slice(t);
                }
            }
            self.indices = kept;
        }
        if self.uvs.len() != self.positions.len() {
            self.uvs.clear();
        }
        if self.colors.len() != self.positions.len() {
            self.colors.clear();
        }
        if self.normals.len() != self.positions.len() {
            self.smooth_normals(0.5);
        }
    }

    /// Smooth normals that keep sharp edges: a corner only averages the faces around it that bend
    /// less than about 60° (`crease_cos`) from its own face. Vertices at the same place are joined
    /// first, so files that repeat them per triangle (STL) still come out smooth.
    pub fn smooth_normals(&mut self, crease_cos: f32) {
        let triangles = self.indices.len() / 3;
        let mut face_area = Vec::with_capacity(triangles);
        let mut face_unit = Vec::with_capacity(triangles);
        for t in self.indices.chunks(3) {
            let (a, b, c) = (self.positions[t[0] as usize], self.positions[t[1] as usize], self.positions[t[2] as usize]);
            let n = cross(sub(b, a), sub(c, a));
            face_area.push(n);
            face_unit.push(normalize(n));
        }
        let (mut lo, mut hi) = ([f32::MAX; 3], [f32::MIN; 3]);
        for &p in &self.positions {
            lo = min3(lo, p);
            hi = max3(hi, p);
        }
        let quantum = (length(sub(hi, lo)) * 1e-5).max(1e-12);
        let mut place: HashMap<[i64; 3], u32> = HashMap::new();
        let group: Vec<u32> = self
            .positions
            .iter()
            .map(|p| {
                let key = [(p[0] / quantum).round() as i64, (p[1] / quantum).round() as i64, (p[2] / quantum).round() as i64];
                let next = place.len() as u32;
                *place.entry(key).or_insert(next)
            })
            .collect();
        let mut around: Vec<Vec<u32>> = vec![Vec::new(); place.len()];
        for (f, t) in self.indices.chunks(3).enumerate() {
            for &i in t {
                around[group[i as usize] as usize].push(f as u32);
            }
        }
        // Every corner gets its own vertex.
        let mut positions = Vec::with_capacity(triangles * 3);
        let mut normals = Vec::with_capacity(triangles * 3);
        let mut uvs = Vec::new();
        let mut colors = Vec::new();
        for (f, t) in self.indices.chunks(3).enumerate() {
            for &i in t {
                let i = i as usize;
                let mut sum = [0.0; 3];
                for &g in &around[group[i] as usize] {
                    if dot(face_unit[f], face_unit[g as usize]) >= crease_cos {
                        sum = add(sum, face_area[g as usize]);
                    }
                }
                normals.push(if length(sum) > 0.0 { normalize(sum) } else { face_unit[f] });
                positions.push(self.positions[i]);
                if !self.uvs.is_empty() {
                    uvs.push(self.uvs[i]);
                }
                if !self.colors.is_empty() {
                    colors.push(self.colors[i]);
                }
            }
        }
        self.indices = (0..positions.len() as u32).collect();
        self.positions = positions;
        self.normals = normals;
        self.uvs = uvs;
        self.colors = colors;
    }
}
