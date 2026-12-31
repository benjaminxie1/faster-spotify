//! Small platform abstraction so Linux-specific and Windows-specific code stay
//! isolated from the shared core.

#[cfg(all(not(unix), not(windows)))]
mod fallback;
#[cfg(unix)]
mod linux;
#[cfg(windows)]
mod windows;

#[cfg(all(not(unix), not(windows)))]
pub use fallback::{default_config_dir, write_secret_file};
#[cfg(unix)]
pub use linux::{default_config_dir, write_secret_file};
#[cfg(windows)]
pub use windows::{default_config_dir, write_secret_file, WindowsCredentialStore};
