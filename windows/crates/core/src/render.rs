//! A small software renderer: a soft studio, a three-quarter camera that fits the model,
//! and a transparent background. The same framing as mac/Sources/Core/ModelScene.swift.
use crate::math::*;
use crate::model::{linear_to_srgb, Rgba, Scene};

#[derive(Clone, Copy)]
struct Hit {
    mesh: u32,
    triangle: u32,
    b1: f32,
    b2: f32,
}

/// Draws `scene` into a `size`×`size` picture, straight RGBA, transparent around the model.
pub fn render(scene: &Scene, size: u32) -> Rgba {
    let size = size.clamp(16, 2048);
    let ss: u32 = if size <= 256 { 3 } else { 2 }; // samples per pixel, per side
    let w = (size * ss) as usize;

    // Fit the corners of each mesh's box, not a sphere: flat models fill the picture too.
    let mut corners = Vec::new();
    let (mut lo, mut hi) = ([f32::MAX; 3], [f32::MIN; 3]);
    for mesh in &scene.meshes {
        let (mut a, mut b) = ([f32::MAX; 3], [f32::MIN; 3]);
        for &i in &mesh.indices {
            let p = mesh.positions[i as usize];
            a = min3(a, p);
            b = max3(b, p);
        }
        if a[0] > b[0] {
            continue;
        }
        for k in 0..8 {
            corners.push([if k & 1 == 0 { a[0] } else { b[0] }, if k & 2 == 0 { a[1] } else { b[1] }, if k & 4 == 0 { a[2] } else { b[2] }]);
        }
        lo = min3(lo, a);
        hi = max3(hi, b);
    }
    if corners.is_empty() || !lo.iter().chain(hi.iter()).all(|v| v.is_finite()) {
        return Rgba::transparent(size, size);
    }
    let center = mul(add(lo, hi), 0.5);
    let radius = (length(sub(hi, lo)) / 2.0).max(1e-4);
    let tan = (15f32).to_radians().tan(); // 30° field of view
    let dir = normalize([0.9, 0.55, 1.2]);
    let right = normalize(cross([0.0, 1.0, 0.0], dir));
    let up = cross(dir, right);
    let mut distance = 0f32;
    for &p in &corners {
        let d = sub(p, center);
        let toward = dot(d, dir);
        distance = distance.max(toward + dot(d, right).abs() / tan).max(toward + dot(d, up).abs() / tan);
    }
    let distance = (distance * 1.08).max(radius * 0.1);
    let eye = add(center, mul(dir, distance));
    let near = radius * 0.01;

    // 1. Visibility: for each sample, the nearest triangle and where on it.
    let mut depth = vec![f32::INFINITY; w * w];
    let mut hits: Vec<Option<Hit>> = vec![None; w * w];
    let wf = w as f32;
    for (mi, mesh) in scene.meshes.iter().enumerate() {
        let projected: Vec<[f32; 3]> = mesh
            .positions
            .iter()
            .map(|&p| {
                let d = sub(p, eye);
                let z = -dot(d, dir);
                let (x, y) = (dot(d, right), dot(d, up));
                [(x / (z * tan) * 0.5 + 0.5) * wf, (0.5 - y / (z * tan) * 0.5) * wf, z]
            })
            .collect();
        for (ti, t) in mesh.indices.chunks(3).enumerate() {
            let (a, b, c) = (projected[t[0] as usize], projected[t[1] as usize], projected[t[2] as usize]);
            if a[2] < near || b[2] < near || c[2] < near {
                continue;
            }
            let area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
            if area.abs() < 1e-12 || !area.is_finite() {
                continue;
            }
            let x0 = a[0].min(b[0]).min(c[0]).floor().max(0.0) as usize;
            let x1 = (a[0].max(b[0]).max(c[0]).ceil() as isize).min(w as isize - 1);
            let y0 = a[1].min(b[1]).min(c[1]).floor().max(0.0) as usize;
            let y1 = (a[1].max(b[1]).max(c[1]).ceil() as isize).min(w as isize - 1);
            if x1 < 0 || y1 < 0 {
                continue;
            }
            let inv_area = 1.0 / area;
            for py in y0..=y1 as usize {
                let sy = py as f32 + 0.5;
                for px in x0..=x1 as usize {
                    let sx = px as f32 + 0.5;
                    let w0 = ((b[0] - sx) * (c[1] - sy) - (b[1] - sy) * (c[0] - sx)) * inv_area;
                    let w1 = ((c[0] - sx) * (a[1] - sy) - (c[1] - sy) * (a[0] - sx)) * inv_area;
                    let w2 = 1.0 - w0 - w1;
                    if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 {
                        continue;
                    }
                    // Perspective-correct: interpolate 1/z on screen.
                    let (p0, p1, p2) = (w0 / a[2], w1 / b[2], w2 / c[2]);
                    let inv_z = p0 + p1 + p2;
                    let z = 1.0 / inv_z;
                    let i = py * w + px;
                    if z < depth[i] {
                        depth[i] = z;
                        hits[i] = Some(Hit { mesh: mi as u32, triangle: ti as u32, b1: p1 * z, b2: p2 * z });
                    }
                }
            }
        }
    }

    // 2. Shading, once per visible sample. Lights follow the camera, so every model is lit well.
    let key = normalize(add(add(mul(right, -0.45), mul(up, 0.85)), mul(dir, 0.55)));
    let fill = normalize(add(add(mul(right, 0.8), mul(up, 0.05)), mul(dir, 0.6)));
    let rim = normalize(add(add(mul(dir, -0.8), mul(up, 0.6)), mul(right, 0.3)));
    let lights = [(key, 1.0f32), (fill, 0.32), (rim, 0.35)];
    let mut color = vec![[0f32; 4]; w * w];
    for (i, hit) in hits.iter().enumerate() {
        let Some(hit) = hit else { continue };
        let mesh = &scene.meshes[hit.mesh as usize];
        let t = &mesh.indices[hit.triangle as usize * 3..hit.triangle as usize * 3 + 3];
        let (i0, i1, i2) = (t[0] as usize, t[1] as usize, t[2] as usize);
        let (b1, b2) = (hit.b1, hit.b2);
        let b0 = 1.0 - b1 - b2;
        let mix3 = |a: V3, b: V3, c: V3| add(add(mul(a, b0), mul(b, b1)), mul(c, b2));
        let p = mix3(mesh.positions[i0], mesh.positions[i1], mesh.positions[i2]);
        let mut n = normalize(mix3(mesh.normals[i0], mesh.normals[i1], mesh.normals[i2]));
        let v = normalize(sub(eye, p));
        if dot(n, v) < 0.0 {
            n = mul(n, -1.0); // both sides of a surface are lit
        }
        let m = &mesh.material;
        let mut albedo = [m.color[0], m.color[1], m.color[2]];
        if !mesh.colors.is_empty() {
            let (c0, c1, c2) = (mesh.colors[i0], mesh.colors[i1], mesh.colors[i2]);
            for k in 0..3 {
                albedo[k] *= c0[k] * b0 + c1[k] * b1 + c2[k] * b2;
            }
        }
        if let (Some(texture), false) = (&m.texture, mesh.uvs.is_empty()) {
            let (u0, u1, u2) = (mesh.uvs[i0], mesh.uvs[i1], mesh.uvs[i2]);
            let s = texture.sample(u0[0] * b0 + u1[0] * b1 + u2[0] * b2, u0[1] * b0 + u1[1] * b1 + u2[1] * b2);
            for k in 0..3 {
                albedo[k] *= s[k];
            }
        }
        let metal = m.metallic.clamp(0.0, 1.0);
        let rough = m.roughness.clamp(0.04, 1.0);

        // Diffuse: a sky above, a darker floor below, and the three lights.
        let mut light = lerp(0.2, 0.5, n[1] * 0.5 + 0.5);
        for (l, strength) in lights {
            light += strength * dot(n, l).max(0.0);
        }
        // Specular: the studio reflected, with a soft box where the key light is.
        let ndv = dot(n, v).max(1e-3);
        let r = sub(mul(n, 2.0 * dot(n, v)), v);
        let sharp = lerp(90.0, 3.0, rough.sqrt());
        let studio = lerp(0.05, 0.85, smoothstep(-0.35, 0.75, r[1])) + 2.2 * dot(r, key).max(0.0).powf(sharp) * (1.0 - rough * 0.7);
        let env = lerp(studio, 0.42, (rough * rough) * 0.8);
        let fresnel = (1.0 - ndv).powi(5) * (1.0 - rough).powi(2);
        let mut out = [0f32; 4];
        for k in 0..3 {
            let f0 = lerp(0.04, albedo[k], metal);
            let f = f0 + (1.0 - f0) * fresnel;
            let c = albedo[k] * (1.0 - metal) * light + f * env * lerp(1.0, 1.6, metal);
            out[k] = linear_to_srgb(shoulder(c));
        }
        out[3] = 1.0;
        color[i] = out;
    }

    // 3. Average the samples of each pixel.
    let mut picture = Rgba::transparent(size, size);
    let n = (ss * ss) as f32;
    for y in 0..size as usize {
        for x in 0..size as usize {
            let mut sum = [0f32; 4];
            for dy in 0..ss as usize {
                for dx in 0..ss as usize {
                    let c = color[(y * ss as usize + dy) * w + x * ss as usize + dx];
                    for k in 0..4 {
                        sum[k] += c[k]; // premultiplied: uncovered samples are all zero
                    }
                }
            }
            let o = (y * size as usize + x) * 4;
            if sum[3] > 0.0 {
                for k in 0..3 {
                    picture.pixels[o + k] = (sum[k] / sum[3] * 255.0).round().clamp(0.0, 255.0) as u8;
                }
                picture.pixels[o + 3] = (sum[3] / n * 255.0).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
    picture
}

/// Keeps colours as they are up to 0.75, then rolls highlights off instead of clipping them.
fn shoulder(c: f32) -> f32 {
    if c <= 0.75 { c.max(0.0) } else { 0.75 + 0.25 * (1.0 - (-(c - 0.75) / 0.25).exp()) }
}
