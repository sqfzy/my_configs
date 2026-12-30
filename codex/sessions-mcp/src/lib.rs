pub mod client;
pub mod provider;

use std::path::PathBuf;

pub fn default_socket() -> PathBuf {
    let home = std::env::var_os("CODEX_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").expect("HOME is set")).join(".codex")
        });
    home.join("app-server-control/app-server-control.sock")
}
