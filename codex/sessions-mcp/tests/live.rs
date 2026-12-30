use std::{sync::Arc, time::Duration};

use codex_sessions_mcp::{client::Client, default_socket, provider::Provider};
use serde_json::json;

#[tokio::test]
#[ignore = "creates a local verification session and sends two short model requests"]
async fn shared_server_round_trip_from_two_clients() {
    let socket = default_socket();
    let provider = Provider {
        client: Arc::new(Client::connect(&socket).await.unwrap()),
        remote: format!("unix://{}", socket.display()),
    };
    let created = provider
        .dispatch(
            "codex_create_session",
            json!({"cwd": "/tmp", "name": "AGY MCP integration check"}),
        )
        .await
        .unwrap();
    let thread = created["thread"]["id"].as_str().unwrap();
    println!("Verification thread: {thread}");
    let empty = provider
        .dispatch("codex_read_session", json!({"thread_id": thread}))
        .await
        .unwrap();
    assert!(empty["history"]["data"].as_array().unwrap().is_empty());
    let first = provider.dispatch("codex_send_message", json!({"thread_id": thread, "message": "Integration test. Do not use tools or modify files. Remember the marker MCP_SHARED_47 and reply with exactly MCP_SHARED_47."})).await.unwrap();
    wait_completed(
        &provider,
        thread,
        first["turn"]["id"].as_str().unwrap(),
        "MCP_SHARED_47",
    )
    .await;
    let listing = provider
        .dispatch("codex_list_sessions", json!({"limit": 100}))
        .await
        .unwrap();
    assert!(
        listing["data"]
            .as_array()
            .unwrap()
            .iter()
            .any(|item| item["id"] == thread)
    );

    // A terminal is another app-server client. Resume this exact thread on a
    // second connection, send a turn, then read the result through the MCP side.
    let terminal = Client::connect(&socket).await.unwrap();
    terminal
        .call(
            "thread/resume",
            json!({"threadId": thread, "excludeTurns": true}),
        )
        .await
        .unwrap();
    let sent = terminal.call("turn/start", json!({"threadId": thread, "input": [{"type": "text", "text": "Without tools, reply with exactly the marker I asked you to remember."}]})).await.unwrap();
    let turn_id = sent["turn"]["id"].as_str().unwrap();
    wait_completed(&provider, thread, turn_id, "MCP_SHARED_47").await;
    let history = provider
        .dispatch("codex_read_session", json!({"thread_id": thread}))
        .await
        .unwrap();
    assert_eq!(history["history"]["data"].as_array().unwrap().len(), 2);
}

async fn wait_completed(provider: &Provider, thread: &str, turn_id: &str, marker: &str) {
    for _ in 0..100 {
        let status = provider
            .dispatch("codex_get_status", json!({"thread_id": thread}))
            .await
            .unwrap();
        let turn = &status["latest_turn"];
        if turn["id"] != turn_id {
            tokio::time::sleep(Duration::from_millis(500)).await;
            continue;
        }
        match turn["status"].as_str() {
            Some("completed") => {
                assert!(
                    turn["items"]
                        .as_array()
                        .unwrap()
                        .iter()
                        .any(|item| item["type"] == "agentMessage"
                            && item["text"]
                                .as_str()
                                .is_some_and(|text| text.contains(marker))),
                    "{status}"
                );
                return;
            }
            Some("failed" | "interrupted") => panic!("unexpected terminal status: {status}"),
            _ => tokio::time::sleep(Duration::from_millis(500)).await,
        }
    }
    panic!("model did not finish within 50 seconds");
}
