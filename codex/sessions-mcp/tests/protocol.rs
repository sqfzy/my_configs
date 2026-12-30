use std::sync::Arc;

use codex_sessions_mcp::{client::Client, provider::Provider};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio::net::{UnixListener, UnixStream};
use tokio_tungstenite::{WebSocketStream, accept_async, tungstenite::Message};

async fn receive(socket: &mut WebSocketStream<UnixStream>) -> Value {
    let message = socket.next().await.unwrap().unwrap().into_text().unwrap();
    serde_json::from_str(&message).unwrap()
}

async fn send(socket: &mut WebSocketStream<UnixStream>, value: Value) {
    socket
        .send(Message::Text(value.to_string().into()))
        .await
        .unwrap();
}

async fn initialize(listener: UnixListener) -> WebSocketStream<UnixStream> {
    let (stream, _) = listener.accept().await.unwrap();
    let mut socket = accept_async(stream).await.unwrap();
    let request = receive(&mut socket).await;
    assert_eq!(request["method"], "initialize");
    send(&mut socket, json!({"id": request["id"], "result": {}})).await;
    assert_eq!(receive(&mut socket).await["method"], "initialized");
    socket
}

#[tokio::test]
async fn responses_are_correlated_among_notifications_and_disconnect_fails_pending_calls() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("server.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let backend = tokio::spawn(async move {
        let mut socket = initialize(listener).await;
        let first = receive(&mut socket).await;
        let second = receive(&mut socket).await;
        send(&mut socket, json!({"method": "turn/started", "params": {"threadId": "thread", "turn": {"id": "turn", "status": "inProgress", "items": []}}})).await;
        for request in [second, first] {
            if request["method"] == "bad" {
                send(&mut socket, json!({"id": request["id"], "error": {"code": -32602, "message": "invalid thread"}})).await;
            } else {
                send(
                    &mut socket,
                    json!({"id": request["id"], "result": {"method": request["method"]}}),
                )
                .await;
            }
        }
        assert_eq!(receive(&mut socket).await["method"], "disconnect");
        socket.close(None).await.unwrap();
    });
    let client = Client::connect(&path).await.unwrap();
    let (good, bad) = tokio::join!(
        client.call("good", json!({})),
        client.call("bad", json!({}))
    );
    assert_eq!(good.unwrap()["method"], "good");
    assert!(bad.unwrap_err().to_string().contains("invalid thread"));
    assert_eq!(
        client.live_turn("thread").await.unwrap()["status"],
        "inProgress"
    );
    let error = tokio::time::timeout(
        std::time::Duration::from_secs(2),
        client.call("disconnect", json!({})),
    )
    .await
    .unwrap()
    .unwrap_err();
    assert!(error.to_string().contains("disconnected"));
    backend.await.unwrap();
}

#[tokio::test]
async fn status_does_not_report_an_active_turn_as_interrupted_from_partial_history() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("server.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let backend = tokio::spawn(async move {
        let mut socket = initialize(listener).await;
        for method in [
            "thread/resume",
            "turn/start",
            "thread/turns/list",
            "thread/read",
            "thread/resume",
        ] {
            let request = receive(&mut socket).await;
            assert_eq!(request["method"], method);
            let result = match method {
                "thread/resume" => json!({"thread": {"id": "thread"}, "modelProvider": "openai"}),
                "turn/start" => {
                    json!({"turn": {"id": "turn", "status": "inProgress", "items": []}})
                }
                "thread/read" => json!({"thread": {"id": "thread", "status": {"type": "idle"}}}),
                _ => {
                    json!({"data": [{"id": "turn", "status": "interrupted", "items": [{"type": "userMessage"}]}]})
                }
            };
            send(&mut socket, json!({"id": request["id"], "result": result})).await;
        }
    });
    let provider = Provider {
        client: Arc::new(Client::connect(&path).await.unwrap()),
        remote: "unix://".into(),
    };
    provider
        .dispatch(
            "codex_send_message",
            json!({"thread_id": "thread", "message": "hello"}),
        )
        .await
        .unwrap();
    let status = provider
        .dispatch("codex_get_status", json!({"thread_id": "thread"}))
        .await
        .unwrap();
    assert_eq!(status["status"]["type"], "active");
    assert_eq!(status["latest_turn"]["status"], "inProgress");
    assert_eq!(status["latest_turn"]["items"].as_array().unwrap().len(), 1);
    backend.await.unwrap();
}

#[tokio::test]
async fn status_refreshes_a_turn_started_on_another_connection() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("server.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let backend = tokio::spawn(async move {
        let mut socket = initialize(listener).await;
        for (method, result) in [
            (
                "thread/turns/list",
                json!({"data": [{"id": "new-turn", "status": "interrupted", "items": []}]}),
            ),
            (
                "thread/read",
                json!({"thread": {"id": "thread", "status": {"type": "idle"}}}),
            ),
            (
                "thread/resume",
                json!({"thread": {"id": "thread", "status": {"type": "active", "activeFlags": []}}}),
            ),
        ] {
            let request = receive(&mut socket).await;
            assert_eq!(request["method"], method);
            send(&mut socket, json!({"id": request["id"], "result": result})).await;
        }
    });
    let provider = Provider {
        client: Arc::new(Client::connect(&path).await.unwrap()),
        remote: "unix://".into(),
    };
    let status = provider
        .dispatch("codex_get_status", json!({"thread_id": "thread"}))
        .await
        .unwrap();
    assert_eq!(status["status"]["type"], "active");
    assert_eq!(status["latest_turn"]["status"], "inProgress");
    backend.await.unwrap();
}

#[tokio::test]
async fn mcp_creation_and_messages_preserve_codex_provider_selection() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("server.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let backend = tokio::spawn(async move {
        let mut socket = initialize(listener).await;
        for (method, result) in [
            ("thread/start", json!({"thread": {"id": "new-thread"}})),
            (
                "thread/resume",
                json!({"thread": {"id": "old-personal-account-thread"}, "modelProvider": "openai"}),
            ),
            (
                "turn/start",
                json!({"turn": {"id": "turn", "status": "inProgress"}}),
            ),
        ] {
            let request = receive(&mut socket).await;
            assert_eq!(request["method"], method);
            if method != "turn/start" {
                assert!(
                    request["params"].get("modelProvider").is_none(),
                    "{method} must leave provider selection to Codex"
                );
            }
            send(&mut socket, json!({"id": request["id"], "result": result})).await;
        }
    });
    let provider = Provider {
        client: Arc::new(Client::connect(&path).await.unwrap()),
        remote: "unix://".into(),
    };
    provider
        .dispatch("codex_create_session", json!({"cwd": "/tmp"}))
        .await
        .unwrap();
    provider
        .dispatch(
            "codex_send_message",
            json!({"thread_id": "old-personal-account-thread", "message": "hello"}),
        )
        .await
        .unwrap();
    backend.await.unwrap();
}

async fn launched_terminal_args(arguments: &[&str]) -> (Vec<String>, String) {
    use std::os::unix::fs::PermissionsExt;
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("server.sock");
    let listener = UnixListener::bind(&path).unwrap();
    let backend = tokio::spawn(async move {
        let _socket = initialize(listener).await;
    });
    let codex = directory.path().join("codex");
    std::fs::write(&codex, "#!/bin/sh\nprintf '%s\\n' \"$@\"\n").unwrap();
    std::fs::set_permissions(&codex, std::fs::Permissions::from_mode(0o755)).unwrap();
    let output = tokio::process::Command::new(env!("CARGO_BIN_EXE_codex-sessions-mcp"))
        .args(["--socket", path.to_str().unwrap(), "terminal"])
        .args(arguments)
        .env(
            "PATH",
            format!(
                "{}:{}",
                directory.path().display(),
                std::env::var("PATH").unwrap()
            ),
        )
        .current_dir(directory.path())
        .output()
        .await
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    backend.await.unwrap();
    let args = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(str::to_owned)
        .collect();
    (
        args,
        directory
            .path()
            .canonicalize()
            .unwrap()
            .to_str()
            .unwrap()
            .to_owned(),
    )
}

#[tokio::test]
async fn remote_fork_and_resume_receive_the_callers_working_directory() {
    for action in ["fork", "resume"] {
        let (args, cwd) = launched_terminal_args(&[action, "session-id"]).await;
        let position = args
            .iter()
            .position(|arg| arg == "--cd")
            .expect("remote terminal must receive --cd");
        assert_eq!(args[position + 1], cwd);
        assert!(args.iter().any(|arg| arg == action));
    }
}

#[tokio::test]
async fn explicit_working_directory_is_preserved_without_adding_a_second_flag() {
    for explicit in [
        vec!["--cd", "/chosen"],
        vec!["-C", "/chosen"],
        vec!["--cd=/chosen"],
        vec!["-C/chosen"],
    ] {
        let mut arguments = Vec::new();
        arguments.extend_from_slice(&explicit);
        arguments.extend_from_slice(&["fork", "session-id"]);
        let (args, _) = launched_terminal_args(&arguments).await;
        assert_eq!(
            args.iter()
                .filter(|arg| *arg == "--cd"
                    || *arg == "-C"
                    || arg.starts_with("--cd=")
                    || arg.starts_with("-C"))
                .count(),
            1
        );
        for argument in explicit {
            assert!(args.iter().any(|arg| arg == argument));
        }
    }
}
