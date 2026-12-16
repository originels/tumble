//! tumble render <model> <out.png> [size]   draws a thumbnail with Tumble's own renderer
//! tumble explorer <model> <out.png> [size] asks Windows for the thumbnail, as Explorer does
//!                                          (proves the installed extension works)
use std::path::Path;
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().collect();
    let size = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(512u32);
    match (args.get(1).map(String::as_str), args.get(2), args.get(3)) {
        (Some("render"), Some(model), Some(out)) => render(Path::new(model), Path::new(out), size),
        #[cfg(windows)]
        (Some("explorer"), Some(model), Some(out)) => explorer::thumbnail(Path::new(model), Path::new(out), size, false),
        #[cfg(windows)]
        (Some("direct"), Some(model), Some(out)) => explorer::thumbnail(Path::new(model), Path::new(out), size, true),
        _ => {
            eprintln!("usage: tumble render <model> <out.png> [size]");
            #[cfg(windows)]
            eprintln!("       tumble explorer <model> <out.png> [size]");
            eprintln!("       tumble direct <model> <out.png> [size]   (loads the installed extension itself)");
            ExitCode::from(64)
        }
    }
}

fn render(model: &Path, out: &Path, size: u32) -> ExitCode {
    let name = model.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let started = std::time::Instant::now();
    match tumble_core::thumbnail_of(model, size) {
        Ok(picture) => {
            if let Err(e) = save(&picture, out) {
                eprintln!("{name}: {e}");
                return ExitCode::from(1);
            }
            println!("{name}: {}×{} in {} ms", picture.width, picture.height, started.elapsed().as_millis());
            ExitCode::SUCCESS
        }
        Err(tumble_core::Error::NoThumbnail) => {
            eprintln!("{name}: {}", tumble_core::Error::NoThumbnail);
            ExitCode::from(2)
        }
        Err(e) => {
            eprintln!("{name}: {e}");
            ExitCode::from(1)
        }
    }
}

fn save(picture: &tumble_core::Rgba, out: &Path) -> Result<(), image::ImageError> {
    image::save_buffer(out, &picture.pixels, picture.width, picture.height, image::ExtendedColorType::Rgba8)
}

#[cfg(windows)]
mod explorer {
    use std::os::windows::ffi::OsStrExt;
    use std::path::Path;
    use std::process::ExitCode;
    use windows::core::PCWSTR;
    use windows::Win32::Foundation::SIZE;
    use windows::Win32::Graphics::Gdi::*;
    use windows::Win32::System::Com::*;
    use windows::Win32::UI::Shell::*;

    pub fn thumbnail(model: &Path, out: &Path, size: u32, direct: bool) -> ExitCode {
        let result = unsafe { if direct { fetch_direct(model, size) } else { fetch(model, size) } };
        match result {
            Ok(picture) => {
                if let Err(e) = super::save(&picture, out) {
                    eprintln!("{e}");
                    return ExitCode::from(1);
                }
                println!("{}: Windows gave a {}×{} thumbnail", model.display(), picture.width, picture.height);
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("{}: no thumbnail from Windows ({e})", model.display());
                ExitCode::from(1)
            }
        }
    }

    unsafe fn fetch(model: &Path, size: u32) -> windows::core::Result<tumble_core::Rgba> {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let absolute = std::fs::canonicalize(model).unwrap_or(model.to_path_buf());
        let text = absolute.to_string_lossy().trim_start_matches(r"\\?\").to_string();
        let wide: Vec<u16> = std::ffi::OsStr::new(&text).encode_wide().chain(Some(0)).collect();
        let item: IShellItemImageFactory = SHCreateItemFromParsingName(PCWSTR(wide.as_ptr()), None)?;
        // Only a real thumbnail, never the file type's icon.
        let bitmap = item.GetImage(SIZE { cx: size as i32, cy: size as i32 }, SIIGBF_THUMBNAILONLY | SIIGBF_BIGGERSIZEOK)?;
        let picture = read_bitmap(bitmap);
        let _ = DeleteObject(bitmap);
        picture.ok_or_else(|| windows::core::Error::from(windows::Win32::Foundation::E_FAIL))
    }

    /// Creates the registered class for this extension in this process and calls it, as Explorer's
    /// thumbnail process would: checks the DLL apart from Explorer.
    unsafe fn fetch_direct(model: &Path, size: u32) -> windows::core::Result<tumble_core::Rgba> {
        use windows::core::{Interface, GUID};
        use windows::Win32::Foundation::BOOL;
        use windows::Win32::UI::Shell::PropertiesSystem::IInitializeWithStream;
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let extension = model.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
        let index = tumble_core::EXTENSIONS.iter().position(|e| *e == extension).unwrap_or(0);
        let class = GUID::from_u128(0x5F2D8A10_6B3C_4E7A_9C41_0D7E2B9A6F00 + index as u128);
        let init: IInitializeWithStream = CoCreateInstance(&class, None, CLSCTX_INPROC_SERVER)?;
        let wide: Vec<u16> = model.as_os_str().encode_wide().chain(Some(0)).collect();
        let stream = SHCreateStreamOnFileEx(PCWSTR(wide.as_ptr()), STGM_READ.0, 0, BOOL(0), None)?;
        init.Initialize(&stream, STGM_READ.0)?;
        let provider: IThumbnailProvider = init.cast()?;
        let mut bitmap = HBITMAP::default();
        let mut alpha = WTS_ALPHATYPE::default();
        provider.GetThumbnail(size, &mut bitmap, &mut alpha)?;
        let picture = read_bitmap(bitmap);
        let _ = DeleteObject(bitmap);
        picture.ok_or_else(|| windows::core::Error::from(windows::Win32::Foundation::E_FAIL))
    }

    unsafe fn read_bitmap(bitmap: HBITMAP) -> Option<tumble_core::Rgba> {
        let mut info = BITMAP::default();
        if GetObjectW(bitmap, std::mem::size_of::<BITMAP>() as i32, Some(&mut info as *mut _ as *mut _)) == 0 {
            return None;
        }
        let (w, h) = (info.bmWidth, info.bmHeight.abs());
        let mut header = BITMAPINFO::default();
        header.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        header.bmiHeader.biWidth = w;
        header.bmiHeader.biHeight = -h; // top row first
        header.bmiHeader.biPlanes = 1;
        header.bmiHeader.biBitCount = 32;
        header.bmiHeader.biCompression = BI_RGB.0;
        let mut pixels = vec![0u8; (w * h * 4) as usize];
        let dc = CreateCompatibleDC(HDC::default());
        let rows = GetDIBits(dc, bitmap, 0, h as u32, Some(pixels.as_mut_ptr() as *mut _), &mut header, DIB_RGB_COLORS);
        let _ = DeleteDC(dc);
        if rows == 0 {
            return None;
        }
        // BGRA, premultiplied, to straight RGBA.
        for p in pixels.chunks_mut(4) {
            p.swap(0, 2);
            let a = p[3] as u32;
            if a > 0 && a < 255 {
                for k in 0..3 {
                    p[k] = ((p[k] as u32 * 255 + a / 2) / a).min(255) as u8;
                }
            }
        }
        Some(tumble_core::Rgba { width: w as u32, height: h as u32, pixels })
    }
}
