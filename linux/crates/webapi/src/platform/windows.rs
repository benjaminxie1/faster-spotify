//! Windows helpers and Credential Manager [`TokenStore`] implementation.
//!
//! Uses `CredWriteW` / `CredReadW` / `CredDeleteW` / `CredFree` directly so no
//! plaintext token file is needed on Windows.

use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};

use windows_sys::Win32::Foundation::{GetLastError, ERROR_NOT_FOUND};
use windows_sys::Win32::Security::Credentials::{
    CredDeleteW, CredFree, CredReadW, CredWriteW, CREDENTIALW, CRED_PERSIST_LOCAL_MACHINE,
    CRED_TYPE_GENERIC,
};

use crate::auth::{TokenStore, Tokens};
use crate::error::ApiError;

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Windows Credential Manager caps generic credential blobs at 2,560 bytes.
const MAX_CRED_BLOB_BYTES: usize = 2_560;

/// Return the default configuration directory on Windows (`%APPDATA%` fallback `%USERPROFILE%`).
pub fn default_config_dir(app_dir: &str) -> Option<PathBuf> {
    std::env::var_os("APPDATA")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(|base| PathBuf::from(base).join(app_dir))
}

/// Atomically write sensitive bytes to `path` (fallback when a caller explicitly chooses files).
pub fn write_secret_file(path: &Path, contents: &[u8]) -> io::Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "path has no parent"))?;
    if !parent.as_os_str().is_empty() {
        fs::create_dir_all(parent)?;
    }

    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("token");
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp_path = parent.join(format!(".{file_name}.{}.{seq}.tmp", std::process::id()));

    let result = (|| -> io::Result<()> {
        let mut file = fs::File::create(&tmp_path)?;
        file.write_all(contents)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&tmp_path, path)?;
        Ok(())
    })();

    if result.is_err() {
        let _ = fs::remove_file(&tmp_path);
    }
    result
}

fn to_wide_null(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(std::iter::once(0)).collect()
}

/// Stores Spotify OAuth tokens in Windows Credential Manager (generic credential).
#[derive(Debug, Clone)]
pub struct WindowsCredentialStore {
    target_name: String,
}

impl WindowsCredentialStore {
    pub fn new(target_name: impl Into<String>) -> Self {
        Self {
            target_name: target_name.into(),
        }
    }

    pub fn target_name(&self) -> &str {
        &self.target_name
    }
}

impl TokenStore for WindowsCredentialStore {
    fn load(&self) -> Result<Option<Tokens>, ApiError> {
        let target = to_wide_null(&self.target_name);
        let mut cred_ptr: *mut CREDENTIALW = ptr::null_mut();

        // SAFETY: `target` is null-terminated UTF-16 and `cred_ptr` receives a
        // buffer released via `CredFree` before returning.
        let ok = unsafe { CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut cred_ptr) };
        if ok == 0 {
            let err = unsafe { GetLastError() };
            if err == ERROR_NOT_FOUND {
                return Ok(None);
            }
            return Err(ApiError::Store(format!(
                "CredReadW failed with Windows error {err}"
            )));
        }

        let parse_res = unsafe {
            let cred = &*cred_ptr;
            let bytes = if cred.CredentialBlob.is_null() || cred.CredentialBlobSize == 0 {
                &[][..]
            } else {
                std::slice::from_raw_parts(cred.CredentialBlob, cred.CredentialBlobSize as usize)
            };
            let parsed = serde_json::from_slice::<Tokens>(bytes)
                .map(Some)
                .map_err(|e| ApiError::Store(format!("corrupt credential entry: {e}")));
            CredFree(cred_ptr.cast());
            parsed
        };
        parse_res
    }

    fn save(&self, tokens: &Tokens) -> Result<(), ApiError> {
        let bytes = serde_json::to_vec(tokens)
            .map_err(|e| ApiError::Store(format!("failed to serialize tokens: {e}")))?;
        if bytes.len() > MAX_CRED_BLOB_BYTES {
            return Err(ApiError::Store(format!(
                "token payload ({} bytes) exceeds Windows Credential Manager limit ({MAX_CRED_BLOB_BYTES} bytes)",
                bytes.len()
            )));
        }

        let mut target = to_wide_null(&self.target_name);
        let mut user = to_wide_null("spotify-user");
        let cred = CREDENTIALW {
            Flags: 0,
            Type: CRED_TYPE_GENERIC,
            TargetName: target.as_mut_ptr(),
            Comment: ptr::null_mut(),
            LastWritten: windows_sys::Win32::Foundation::FILETIME {
                dwLowDateTime: 0,
                dwHighDateTime: 0,
            },
            CredentialBlobSize: bytes.len() as u32,
            CredentialBlob: bytes.as_ptr().cast_mut(),
            Persist: CRED_PERSIST_LOCAL_MACHINE,
            AttributeCount: 0,
            Attributes: ptr::null_mut(),
            TargetAlias: ptr::null_mut(),
            UserName: user.as_mut_ptr(),
        };

        // SAFETY: `target`, `user`, and `bytes` live for the entire `CredWriteW` call.
        let ok = unsafe { CredWriteW(&cred, 0) };
        if ok == 0 {
            let err = unsafe { GetLastError() };
            return Err(ApiError::Store(format!(
                "CredWriteW failed with Windows error {err}"
            )));
        }
        Ok(())
    }

    fn clear(&self) -> Result<(), ApiError> {
        let target = to_wide_null(&self.target_name);
        // SAFETY: `target` is null-terminated UTF-16.
        let ok = unsafe { CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) };
        if ok == 0 {
            let err = unsafe { GetLastError() };
            if err == ERROR_NOT_FOUND {
                return Ok(());
            }
            return Err(ApiError::Store(format!(
                "CredDeleteW failed with Windows error {err}"
            )));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_credential_store_roundtrip_and_clear() {
        let target = format!(
            "FasterSpotifyTest/{}/{}",
            std::process::id(),
            TMP_COUNTER.fetch_add(1, Ordering::Relaxed)
        );
        let store = WindowsCredentialStore::new(&target);
        let _ = store.clear();
        assert!(store.load().unwrap().is_none());

        let tokens = Tokens {
            access_token: "win-test-access".into(),
            refresh_token: Some("win-test-refresh".into()),
            expires_at_unix_ms: 999_999,
            scope: Some("user-read-playback-state".into()),
        };
        store.save(&tokens).unwrap();
        assert_eq!(store.load().unwrap(), Some(tokens));

        store.clear().unwrap();
        assert!(store.load().unwrap().is_none());
    }
}
