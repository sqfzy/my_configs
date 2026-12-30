use std::{collections::HashMap, path::Path, sync::Arc, time::Duration};

use eyre::{Result, WrapErr, bail, eyre};
use futures_util::{
    SinkExt, StreamExt,
    stream::{SplitSink, SplitStream},
};
use serde_json::{Value, json};
use tokio::{
    net::UnixStream,
    sync::{Mutex, oneshot},
    time::timeout,
};
use tokio_tungstenite::{WebSocketStream, client_async, tungstenite::Message};

type Writer = SplitSink<WebSocketStream<UnixStream>, Message>;
type Reply = oneshot::Sender<Result<Value, String>>;

pub struct Client {
    writer: Arc<Mutex<Writer>>,
    pending: Arc<Mutex<HashMap<u64, Reply>>>,
    next_id: std::sync::atomic::AtomicU64,
    reader_task: tokio::task::JoinHandle<()>,
    interactive_requests: Arc<Mutex<HashMap<String, Value>>>,
    turns: Arc<Mutex<HashMap<String, Value>>>,
}

impl Client {
    pub async fn connect(socket: &Path) -> Result<Self> {
        let stream = UnixStream::connect(socket).await.wrap_err_with(|| {
            format!(
                "connect to {}; run codex app-server daemon start",
                socket.display()
            )
        })?;
        let (websocket, _) = client_async("ws://localhost/", stream).await?;
        let (writer, reader) = websocket.split();
        let pending = Arc::new(Mutex::new(HashMap::<u64, Reply>::new()));
        let writer = Arc::new(Mutex::new(writer));
        let interactive_requests = Arc::new(Mutex::new(HashMap::new()));
        let turns = Arc::new(Mutex::new(HashMap::new()));
        let reader_task = tokio::spawn(receive_messages(
            reader,
            writer.clone(),
            pending.clone(),
            interactive_requests.clone(),
            turns.clone(),
        ));
        let client = Self {
            writer,
            pending,
            next_id: std::sync::atomic::AtomicU64::new(1),
            reader_task,
            interactive_requests,
            turns,
        };
        client
            .call(
                "initialize",
                json!({"clientInfo": {"name": "codex_sessions_mcp", "version": env!("CARGO_PKG_VERSION")}}),
            )
            .await?;
        client.write(json!({"method": "initialized"})).await?;
        Ok(client)
    }

    pub async fn interactive_requests(&self, thread_id: &str) -> Vec<Value> {
        self.interactive_requests
            .lock()
            .await
            .values()
            .filter(|request| request["params"]["threadId"] == thread_id)
            .cloned()
            .collect()
    }

    pub async fn live_turn(&self, thread_id: &str) -> Option<Value> {
        self.turns.lock().await.get(thread_id).cloned()
    }

    async fn write(&self, value: Value) -> Result<()> {
        self.writer
            .lock()
            .await
            .send(Message::Text(value.to_string().into()))
            .await
            .wrap_err("write to Codex app-server")
    }

    pub async fn call(&self, method: &str, params: Value) -> Result<Value> {
        let id = self
            .next_id
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let (sender, receiver) = oneshot::channel();
        self.pending.lock().await.insert(id, sender);
        if let Err(error) = self
            .write(json!({"id": id, "method": method, "params": params}))
            .await
        {
            self.pending.lock().await.remove(&id);
            return Err(error);
        }
        let response = timeout(Duration::from_secs(60), receiver).await;
        self.pending.lock().await.remove(&id);
        match response {
            Ok(Ok(Ok(value))) => {
                if method == "turn/start"
                    && let Some(thread) = params["threadId"].as_str()
                {
                    let mut turns = self.turns.lock().await;
                    let current = turns
                        .entry(thread.to_owned())
                        .or_insert_with(|| value["turn"].clone());
                    // Completion can arrive before the start response is dispatched.
                    if current["id"] != value["turn"]["id"] {
                        *current = value["turn"].clone();
                    }
                }
                Ok(value)
            }
            Ok(Ok(Err(error))) => bail!("{method}: {error}"),
            Ok(Err(_)) => Err(eyre!(
                "app-server disconnected during {method}; reconnect the MCP server"
            )),
            Err(_) => bail!(
                "{method} timed out; its outcome is unknown, check session status before retrying"
            ),
        }
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        self.reader_task.abort();
    }
}

async fn receive_messages(
    mut reader: SplitStream<WebSocketStream<UnixStream>>,
    writer: Arc<Mutex<Writer>>,
    pending: Arc<Mutex<HashMap<u64, Reply>>>,
    requests: Arc<Mutex<HashMap<String, Value>>>,
    turns: Arc<Mutex<HashMap<String, Value>>>,
) {
    // Responses and turn notifications share one connection. Fail pending
    // requests when the reader disconnects rather than waiting for a timeout.
    while let Some(message) = reader.next().await {
        let message = match message {
            Ok(Message::Text(text)) => text,
            Ok(Message::Close(_)) | Err(_) => break,
            Ok(Message::Ping(bytes)) => {
                if writer
                    .lock()
                    .await
                    .send(Message::Pong(bytes))
                    .await
                    .is_err()
                {
                    break;
                }
                continue;
            }
            _ => continue,
        };
        let value: Value = match serde_json::from_str(&message) {
            Ok(value) => value,
            Err(error) => {
                tracing::warn!(%error, "invalid app-server message");
                break;
            }
        };
        if value.get("method").is_some() {
            handle_notification(&value, &requests, &turns).await;
            continue;
        }
        if let Some(id) = value["id"].as_u64()
            && let Some(reply) = pending.lock().await.remove(&id)
        {
            let result = if let Some(error) = value.get("error") {
                Err(error.to_string())
            } else {
                Ok(value["result"].clone())
            };
            let _ = reply.send(result);
        }
    }
    pending.lock().await.clear();
}

async fn handle_notification(
    value: &Value,
    requests: &Mutex<HashMap<String, Value>>,
    turns: &Mutex<HashMap<String, Value>>,
) {
    if matches!(
        value["method"].as_str(),
        Some("turn/started" | "turn/completed")
    ) {
        if let Some(thread) = value["params"]["threadId"].as_str() {
            turns
                .lock()
                .await
                .insert(thread.to_owned(), value["params"]["turn"].clone());
        }
    } else if value["method"] == "item/completed" {
        let params = &value["params"];
        if let Some(thread) = params["threadId"].as_str()
            && let Some(turn) = turns.lock().await.get_mut(thread)
            && turn["id"] == params["turnId"]
            && let Some(items) = turn["items"].as_array_mut()
        {
            items.push(params["item"].clone());
        }
    }
    if value.get("id").is_some() {
        tracing::warn!(method = ?value["method"], "app-server requested interactive input; open the shared terminal");
        requests
            .lock()
            .await
            .insert(value["id"].to_string(), value.clone());
    } else if value["method"] == "serverRequest/resolved" {
        requests
            .lock()
            .await
            .remove(&value["params"]["requestId"].to_string());
    }
}
