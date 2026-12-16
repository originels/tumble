//! The preview picture Blender stores in every .blend it saves (the `TEST` block), read without
//! Blender. The same reader as mac/Sources/Core/BlendThumbnail.swift.
use crate::{model::Rgba, Error};
use std::io::{self, Cursor, Read};

/// The picture sits near the start; past this much, there is none.
const MAX_SCAN: u64 = 64 << 20;

pub fn thumbnail(reader: &mut dyn Read) -> Result<Rgba, Error> {
    // Plain, gzip (Blender 2.x "compress") or zstd (Blender 3.0+): look at the first bytes.
    let mut magic = [0u8; 4];
    let got = read_up_to(reader, &mut magic)?;
    let start = Cursor::new(magic[..got].to_vec()).chain(reader);
    let mut stream: Box<dyn Read + '_> = if magic == [0x28, 0xB5, 0x2F, 0xFD] {
        Box::new(zstd::stream::read::Decoder::new(start)?)
    } else if magic[..2] == [0x1F, 0x8B] {
        Box::new(flate2::read::MultiGzDecoder::new(start))
    } else {
        Box::new(start)
    };
    parse(&mut stream).map_err(|e| match e {
        Failure::Io(e) if e.kind() == io::ErrorKind::UnexpectedEof => Error::NoThumbnail,
        Failure::Io(e) => Error::Damaged(e.to_string()),
        Failure::Error(e) => e,
    })
}

enum Failure {
    Io(io::Error),
    Error(Error),
}

impl From<io::Error> for Failure {
    fn from(e: io::Error) -> Self {
        Failure::Io(e)
    }
}

fn not_blend() -> Failure {
    Failure::Error(Error::Damaged("not a .blend file".into()))
}

fn parse(r: &mut dyn Read) -> Result<Rgba, Failure> {
    // Legacy header: "BLENDER" + pointer size ('_' 4, '-' 8) + endianness ('v' little, 'V' big) + "300".
    // Blender 5.0+: "BLENDER" + header size ("17") + '-' + format version ("01") + 'v' + "0500".
    let mut head = [0u8; 12];
    r.read_exact(&mut head).map_err(|_| not_blend())?;
    if &head[..7] != b"BLENDER" {
        return Err(not_blend());
    }
    let (pointer, little, large) = if head[7] == b'_' || head[7] == b'-' {
        (if head[7] == b'_' { 4 } else { 8 }, head[8] == b'v', false)
    } else {
        let digits = |a: u8, b: u8| -> Option<usize> {
            (a.is_ascii_digit() && b.is_ascii_digit()).then(|| ((a - b'0') * 10 + (b - b'0')) as usize)
        };
        let size = digits(head[7], head[8]).ok_or_else(not_blend)?;
        if size < 17 {
            return Err(Failure::Error(Error::Damaged("bad .blend header".into())));
        }
        let mut rest = vec![0u8; size - 12];
        r.read_exact(&mut rest)?;
        let format = digits(head[10], head[11]).unwrap_or(0);
        (if head[9] == b'_' { 4 } else { 8 }, rest[0] == b'v', format >= 1)
    };

    let u32_at = |b: &[u8]| if little { u32::from_le_bytes(b[..4].try_into().unwrap()) } else { u32::from_be_bytes(b[..4].try_into().unwrap()) };
    let i64_at = |b: &[u8]| if little { i64::from_le_bytes(b[..8].try_into().unwrap()) } else { i64::from_be_bytes(b[..8].try_into().unwrap()) };

    let block_header = if large { 32 } else { 16 + pointer };
    let mut scanned = 0u64;
    let mut header = vec![0u8; block_header];
    loop {
        r.read_exact(&mut header)?;
        let code = &header[..4];
        // Legacy: code, len (4), old pointer, SDNAnr, nr. Large: code, SDNAnr, old (8), len (8), nr (8).
        let length = if large { i64_at(&header[16..]) } else { u32_at(&header[4..]) as i32 as i64 };
        if length < 0 {
            return Err(Failure::Error(Error::Damaged("bad block in .blend".into())));
        }
        if code == b"TEST" {
            let mut size = [0u8; 8];
            r.read_exact(&mut size)?;
            let (w, h) = (u32_at(&size[..]) as i32, u32_at(&size[4..]) as i32);
            if w <= 0 || h <= 0 || w > 2048 || h > 2048 || length < 8 + w as i64 * h as i64 * 4 {
                return Err(Failure::Error(Error::Damaged("bad preview in .blend".into())));
            }
            let (w, h) = (w as usize, h as usize);
            let mut pixels = vec![0u8; w * h * 4];
            r.read_exact(&mut pixels)?;
            // Stored bottom row first.
            let row = w * 4;
            let mut flipped = vec![0u8; pixels.len()];
            for y in 0..h {
                flipped[y * row..(y + 1) * row].copy_from_slice(&pixels[(h - 1 - y) * row..(h - y) * row]);
            }
            return Ok(Rgba { width: w as u32, height: h as u32, pixels: flipped });
        }
        // The picture is written before the scene: once the scene starts, there is none.
        if code.starts_with(b"ENDB") || code == b"DNA1" || scanned > MAX_SCAN {
            return Err(Failure::Error(Error::NoThumbnail));
        }
        let skipped = io::copy(&mut (&mut *r).take(length as u64), &mut io::sink())?;
        if skipped < length as u64 {
            return Err(Failure::Error(Error::NoThumbnail));
        }
        scanned += block_header as u64 + length as u64;
    }
}

fn read_up_to(r: &mut dyn Read, buf: &mut [u8]) -> io::Result<usize> {
    let mut n = 0;
    while n < buf.len() {
        match r.read(&mut buf[n..])? {
            0 => break,
            k => n += k,
        }
    }
    Ok(n)
}
