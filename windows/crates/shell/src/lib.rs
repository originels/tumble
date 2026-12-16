//! The Explorer extension: a thumbnail provider (IThumbnailProvider) for 3D files.
//! `regsvr32 tumble_shell.dll` registers it for the current user only, no administrator needed.
#![cfg(windows)]
#![allow(non_snake_case)]

use std::ffi::c_void;
use std::io::{BufReader, Read};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use windows::core::*;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::LibraryLoader::GetModuleFileNameW;
use windows::Win32::System::SystemServices::DLL_PROCESS_ATTACH;
use windows::Win32::UI::Shell::PropertiesSystem::*;
use windows::Win32::UI::Shell::*;

/// One class per extension, so each provider knows what it reads: Explorer only hands it a stream.
/// {5F2D8A10-6B3C-4E7A-9C41-0D7E2B9A6F0n}, n = index in EXTENSIONS.
const CLSID_BASE: u128 = 0x5F2D8A10_6B3C_4E7A_9C41_0D7E2B9A6F00;
const THUMBNAIL_HANDLER: &str = "{e357fccd-a995-4576-b01f-234630154e96}";

fn clsid(index: usize) -> GUID {
    GUID::from_u128(CLSID_BASE + index as u128)
}

fn clsid_string(index: usize) -> String {
    let v = CLSID_BASE + index as u128;
    let h = format!("{v:032X}");
    format!("{{{}-{}-{}-{}-{}}}", &h[0..8], &h[8..12], &h[12..16], &h[16..20], &h[20..32])
}

fn extension_for(guid: &GUID) -> Option<&'static str> {
    tumble_core::EXTENSIONS.iter().enumerate().find(|(i, _)| clsid(*i) == *guid).map(|(_, e)| *e)
}

static MODULE: AtomicUsize = AtomicUsize::new(0);

// MARK: the provider

#[implement(IInitializeWithStream, IThumbnailProvider)]
struct Provider {
    extension: &'static str,
    stream: Mutex<Option<IStream>>,
}

impl IInitializeWithStream_Impl for Provider_Impl {
    fn Initialize(&self, stream: Option<&IStream>, _mode: u32) -> Result<()> {
        let mut slot = self.stream.lock().map_err(|_| Error::from(E_UNEXPECTED))?;
        if slot.is_some() {
            return Err(HRESULT::from_win32(ERROR_ALREADY_INITIALIZED.0).into());
        }
        *slot = Some(stream.ok_or(Error::from(E_INVALIDARG))?.clone());
        Ok(())
    }
}

impl IThumbnailProvider_Impl for Provider_Impl {
    fn GetThumbnail(&self, cx: u32, bitmap: *mut HBITMAP, alpha: *mut WTS_ALPHATYPE) -> Result<()> {
        if bitmap.is_null() || alpha.is_null() {
            return Err(E_POINTER.into());
        }
        let stream = self.stream.lock().map_err(|_| Error::from(E_UNEXPECTED))?.clone().ok_or(Error::from(E_UNEXPECTED))?;
        let extension = self.extension;
        // A file Tumble can't read must never take Explorer's thumbnail process down with it.
        let picture = std::panic::catch_unwind(move || {
            let mut reader = BufReader::with_capacity(1 << 20, StreamReader(stream));
            tumble_core::thumbnail(extension, &mut reader, None, cx.clamp(16, 1024))
        })
        .map_err(|_| Error::from(E_FAIL))?
        .map_err(|_| Error::from(E_FAIL))?;
        unsafe {
            *bitmap = make_bitmap(&picture)?;
            *alpha = WTSAT_ARGB;
        }
        Ok(())
    }
}

struct StreamReader(IStream);

impl Read for StreamReader {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let mut got = 0u32;
        let wanted = buf.len().min(u32::MAX as usize) as u32;
        let hr = unsafe { self.0.Read(buf.as_mut_ptr() as *mut c_void, wanted, Some(&mut got)) };
        if hr.is_err() {
            return Err(std::io::Error::other(format!("stream read failed: {hr:?}")));
        }
        Ok(got as usize)
    }
}

/// A top-down 32-bit DIB, premultiplied BGRA, as Explorer wants it.
unsafe fn make_bitmap(picture: &tumble_core::Rgba) -> Result<HBITMAP> {
    let mut info = BITMAPINFO::default();
    info.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
    info.bmiHeader.biWidth = picture.width as i32;
    info.bmiHeader.biHeight = -(picture.height as i32);
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB.0;
    let mut bits: *mut c_void = std::ptr::null_mut();
    let bitmap = CreateDIBSection(HDC::default(), &info, DIB_RGB_COLORS, &mut bits, HANDLE::default(), 0)?;
    if bits.is_null() {
        let _ = DeleteObject(bitmap);
        return Err(E_OUTOFMEMORY.into());
    }
    let out = std::slice::from_raw_parts_mut(bits as *mut u8, picture.pixels.len());
    for (o, p) in out.chunks_mut(4).zip(picture.pixels.chunks(4)) {
        let a = p[3] as u32;
        o[0] = ((p[2] as u32 * a + 127) / 255) as u8;
        o[1] = ((p[1] as u32 * a + 127) / 255) as u8;
        o[2] = ((p[0] as u32 * a + 127) / 255) as u8;
        o[3] = p[3];
    }
    Ok(bitmap)
}

// MARK: the class factory

#[implement(IClassFactory)]
struct Factory {
    extension: &'static str,
}

impl IClassFactory_Impl for Factory_Impl {
    fn CreateInstance(&self, outer: Option<&IUnknown>, iid: *const GUID, object: *mut *mut c_void) -> Result<()> {
        if object.is_null() {
            return Err(E_POINTER.into());
        }
        unsafe { *object = std::ptr::null_mut() };
        if outer.is_some() {
            return Err(CLASS_E_NOAGGREGATION.into());
        }
        let unknown: IUnknown = Provider { extension: self.extension, stream: Mutex::new(None) }.into();
        unsafe { unknown.query(iid, object).ok() }
    }

    fn LockServer(&self, _lock: BOOL) -> Result<()> {
        Ok(())
    }
}

// MARK: DLL exports

#[no_mangle]
pub extern "system" fn DllMain(module: HINSTANCE, reason: u32, _reserved: *mut c_void) -> BOOL {
    if reason == DLL_PROCESS_ATTACH {
        MODULE.store(module.0 as usize, Ordering::Relaxed);
    }
    TRUE
}

#[no_mangle]
pub unsafe extern "system" fn DllGetClassObject(class: *const GUID, iid: *const GUID, object: *mut *mut c_void) -> HRESULT {
    if object.is_null() || class.is_null() {
        return E_POINTER;
    }
    *object = std::ptr::null_mut();
    let Some(extension) = extension_for(&*class) else { return CLASS_E_CLASSNOTAVAILABLE };
    let factory: IClassFactory = Factory { extension }.into();
    factory.query(iid, object)
}

#[no_mangle]
pub extern "system" fn DllCanUnloadNow() -> HRESULT {
    S_FALSE
}

#[no_mangle]
pub extern "system" fn DllRegisterServer() -> HRESULT {
    match register() {
        Ok(()) => {
            notify();
            S_OK
        }
        Err(_) => E_FAIL,
    }
}

#[no_mangle]
pub extern "system" fn DllUnregisterServer() -> HRESULT {
    unregister();
    notify();
    S_OK
}

fn module_path() -> String {
    let mut buffer = vec![0u16; 32768];
    let n = unsafe { GetModuleFileNameW(HMODULE(MODULE.load(Ordering::Relaxed) as *mut c_void), &mut buffer) } as usize;
    String::from_utf16_lossy(&buffer[..n])
}

/// HKCU\Software\Classes: for this user only.
fn classes() -> std::io::Result<winreg::RegKey> {
    Ok(winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).create_subkey(r"Software\Classes")?.0)
}

fn register() -> std::io::Result<()> {
    let classes = classes()?;
    let dll = module_path();
    for (i, extension) in tumble_core::EXTENSIONS.iter().enumerate() {
        let id = clsid_string(i);
        let (class, _) = classes.create_subkey(format!(r"CLSID\{id}"))?;
        class.set_value("", &format!("Tumble thumbnails (.{extension})"))?;
        let (server, _) = class.create_subkey("InprocServer32")?;
        server.set_value("", &dll)?;
        server.set_value("ThreadingModel", &"Apartment")?;
        for base in [format!(".{extension}"), format!(r"SystemFileAssociations\.{extension}")] {
            let (handler, _) = classes.create_subkey(format!(r"{base}\ShellEx\{THUMBNAIL_HANDLER}"))?;
            handler.set_value("", &id)?;
        }
    }
    Ok(())
}

fn unregister() {
    let Ok(classes) = classes() else { return };
    for (i, extension) in tumble_core::EXTENSIONS.iter().enumerate() {
        let id = clsid_string(i);
        let _ = classes.delete_subkey_all(format!(r"CLSID\{id}"));
        for base in [format!(".{extension}"), format!(r"SystemFileAssociations\.{extension}")] {
            let path = format!(r"{base}\ShellEx\{THUMBNAIL_HANDLER}");
            // Only remove the handler if it is still ours.
            let ours = classes.open_subkey(&path).and_then(|k| k.get_value::<String, _>("")).map(|v| v == id).unwrap_or(false);
            if ours {
                let _ = classes.delete_subkey(&path);
            }
        }
    }
}

fn notify() {
    unsafe { SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, None, None) };
}
