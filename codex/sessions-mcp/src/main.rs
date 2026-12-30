use std::{path::PathBuf, process::Command, sync::Arc};

use codex_sessions_mcp::{client::Client, default_socket, provider::Provider};
use eyre::{Result, WrapErr, bail};
use rmcp::ServiceExt;

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_ansi(false)
        .with_max_level(tracing::Level::WARN)
        .with_writer(std::io::stderr)
        .init();
    let mut args = std::env::args().skip(1);
    let mut socket = default_socket();
    let mut mode = args.next();
    if mode.as_deref() == Some("--socket") {
        socket = PathBuf::from(
            args.next()
                .ok_or_else(|| eyre::eyre!("--socket requires a path"))?,
        );
        mode = args.next();
    }
    let remote = format!("unix://{}", socket.display());
    match mode.as_deref() {
        Some("terminal") => {
            let client = connect_shared(&socket).await?;
            drop(client);
            use std::os::unix::process::CommandExt;
            let mut command = Command::new("codex");
            command.args(["--remote", &remote, "--no-alt-screen"]);
            let rest: Vec<_> = args.collect();
            let explicit_cwd =
                rest.iter()
                    .take_while(|argument| *argument != "--")
                    .any(|argument| {
                        argument == "--cd"
                            || argument.starts_with("--cd=")
                            || argument.starts_with("-C")
                    });
            if !explicit_cwd {
                // Remote fork/resume cannot infer the terminal's local cwd.
                command.arg("--cd").arg(std::env::current_dir()?);
            }
            if let Some(id) = rest.first().filter(|id| !id.starts_with('-')) {
                command.args(["resume", id]).args(&rest[1..]);
            } else {
                command.args(rest);
            }
            Err(command.exec()).wrap_err("open shared Codex terminal")
        }
        None | Some("--stdio") => {
            if args.next().is_some() {
                bail!("unexpected arguments");
            }
            let client = Arc::new(connect_shared(&socket).await?);
            Provider { client, remote }
                .serve(rmcp::transport::stdio())
                .await?
                .waiting()
                .await?;
            Ok(())
        }
        _ => bail!("usage: codex-sessions-mcp [--socket PATH] [--stdio | terminal [THREAD_ID]]"),
    }
}

async fn connect_shared(socket: &std::path::Path) -> Result<Client> {
    match Client::connect(socket).await {
        Ok(client) => Ok(client),
        Err(error) => {
            let unavailable = error.downcast_ref::<std::io::Error>().is_some_and(|error| {
                matches!(
                    error.kind(),
                    std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused
                )
            });
            if !unavailable || socket != default_socket() {
                return Err(error);
            }
            let output = tokio::process::Command::new("codex")
                .args(["app-server", "daemon", "start"])
                .output()
                .await
                .wrap_err("start Codex app-server daemon")?;
            if !output.status.success() {
                bail!(
                    "could not start Codex app-server daemon: {}",
                    String::from_utf8_lossy(&output.stderr)
                );
            }
            wait_for_service(socket).await
        }
    }
}

async fn wait_for_service(socket: &std::path::Path) -> Result<Client> {
    // Allow the daemon to finish binding its Unix socket.
    for _ in 0..100 {
        match Client::connect(socket).await {
            Ok(client) => return Ok(client),
            Err(error)
                if error.downcast_ref::<std::io::Error>().is_some_and(|error| {
                    matches!(
                        error.kind(),
                        std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused
                    )
                }) =>
            {
                tokio::time::sleep(std::time::Duration::from_millis(100)).await
            }
            Err(error) => return Err(error),
        }
    }
    bail!(
        "Codex app-server did not bind {}; check the daemon logs",
        socket.display()
    )
}
