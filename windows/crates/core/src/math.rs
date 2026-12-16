pub type V3 = [f32; 3];

pub fn add(a: V3, b: V3) -> V3 { [a[0] + b[0], a[1] + b[1], a[2] + b[2]] }
pub fn sub(a: V3, b: V3) -> V3 { [a[0] - b[0], a[1] - b[1], a[2] - b[2]] }
pub fn mul(a: V3, k: f32) -> V3 { [a[0] * k, a[1] * k, a[2] * k] }
pub fn dot(a: V3, b: V3) -> f32 { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
pub fn cross(a: V3, b: V3) -> V3 {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}
pub fn length(a: V3) -> f32 { dot(a, a).sqrt() }
pub fn normalize(a: V3) -> V3 {
    let l = length(a);
    if l > 1e-20 { mul(a, 1.0 / l) } else { [0.0, 1.0, 0.0] }
}
pub fn min3(a: V3, b: V3) -> V3 { [a[0].min(b[0]), a[1].min(b[1]), a[2].min(b[2])] }
pub fn max3(a: V3, b: V3) -> V3 { [a[0].max(b[0]), a[1].max(b[1]), a[2].max(b[2])] }
pub fn lerp(a: f32, b: f32, t: f32) -> f32 { a + (b - a) * t }
pub fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// A column-major 4×4 matrix, as glTF writes it: `m[column][row]`.
pub type M4 = [[f32; 4]; 4];

pub const IDENTITY: M4 = [[1.0, 0.0, 0.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0]];

pub fn mat_mul(a: &M4, b: &M4) -> M4 {
    let mut out = [[0.0f32; 4]; 4];
    for c in 0..4 {
        for r in 0..4 {
            out[c][r] = (0..4).map(|k| a[k][r] * b[c][k]).sum();
        }
    }
    out
}

pub fn transform_point(m: &M4, p: V3) -> V3 {
    let mut out = [0.0; 3];
    for r in 0..3 {
        out[r] = m[0][r] * p[0] + m[1][r] * p[1] + m[2][r] * p[2] + m[3][r];
    }
    out
}

/// Normals go through the cofactor matrix (the inverse transpose, up to scale).
pub fn transform_normal(m: &M4, n: V3) -> V3 {
    let c0 = [m[0][0], m[0][1], m[0][2]];
    let c1 = [m[1][0], m[1][1], m[1][2]];
    let c2 = [m[2][0], m[2][1], m[2][2]];
    let out = add(add(mul(cross(c1, c2), n[0]), mul(cross(c2, c0), n[1])), mul(cross(c0, c1), n[2]));
    normalize(out)
}
