use std::sync::Arc;

use eyre::{Result, bail};
use rmcp::{
    ErrorData, RoleServer, ServerHandler,
    model::{
        CallToolRequestParams, CallToolResponse, CallToolResult, ContentBlock, Implementation,
        ListToolsResult, PaginatedRequestParams, ServerCapabilities, ServerConfig, Tool,
        ToolAnnotations,
    },
    service::RequestContext,
};
use serde::Deserialize;
use serde_json::{Value, json};

use crate::client::Client;

pub struct Provider {
    pub client: Arc<Client>,
    pub remote: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ListArgs {
    cursor: Option<String>,
    limit: Option<u32>,
    cwd: Option<String>,
    search: Option<String>,
    provider: Option<String>,
    #[serde(default)]
    archived: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ReadArgs {
    thread_id: String,
    cursor: Option<String>,
    limit: Option<u32>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateArgs {
    cwd: String,
    model: Option<String>,
    name: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SendArgs {
    thread_id: String,
    message: String,
    model: Option<String>,
    effort: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct StatusArgs {
    thread_id: String,
}

impl Provider {
    pub async fn dispatch(&self, name: &str, arguments: Value) -> Result<Value> {
        match name {
            "codex_list_sessions" => self.list_sessions(serde_json::from_value(arguments)?).await,
            "codex_read_session" => self.read_session(serde_json::from_value(arguments)?).await,
            "codex_create_session" => {
                self.create_session(serde_json::from_value(arguments)?)
                    .await
            }
            "codex_send_message" => self.send_message(serde_json::from_value(arguments)?).await,
            "codex_get_status" => self.get_status(serde_json::from_value(arguments)?).await,
            _ => bail!("unknown tool: {name}"),
        }
    }

    async fn list_sessions(&self, args: ListArgs) -> Result<Value> {
        self.client.call("thread/list", json!({
            "cursor": args.cursor, "limit": args.limit.unwrap_or(20),
            "cwd": args.cwd, "searchTerm": args.search, "archived": args.archived,
            "modelProviders": args.provider.map(|provider| vec![provider]).unwrap_or_default(),
            "sortKey": "updated_at", "sourceKinds": ["cli", "exec", "appServer", "vscode"]
        })).await
    }

    async fn read_session(&self, args: ReadArgs) -> Result<Value> {
        let metadata = self
            .client
            .call("thread/read", json!({"threadId": args.thread_id}))
            .await?;
        let history = self
            .client
            .call(
                "thread/turns/list",
                json!({
                    "threadId": args.thread_id, "cursor": args.cursor,
                    "limit": args.limit.unwrap_or(10), "sortDirection": "desc", "itemsView": "full"
                }),
            )
            .await?;
        Ok(json!({"thread": metadata["thread"], "history": history}))
    }

    async fn create_session(&self, args: CreateArgs) -> Result<Value> {
        if !std::path::Path::new(&args.cwd).is_absolute() {
            bail!("cwd must be an absolute project directory");
        }
        let mut created = self
            .client
            .call(
                "thread/start",
                json!({
                    "cwd": args.cwd, "model": args.model
                }),
            )
            .await?;
        let thread_id = created["thread"]["id"].as_str().unwrap();
        if let Some(name) = args.name {
            self.client
                .call(
                    "thread/name/set",
                    json!({"threadId": thread_id, "name": name}),
                )
                .await?;
            created["thread"]["name"] = json!(name);
        }
        created["terminal_command"] =
            json!(self.terminal_command(created["thread"]["id"].as_str().unwrap()));
        Ok(created)
    }

    async fn send_message(&self, args: SendArgs) -> Result<Value> {
        self.client
            .call(
                "thread/resume",
                json!({"threadId": args.thread_id, "excludeTurns": true}),
            )
            .await?;
        self.client
            .call(
                "turn/start",
                json!({
                    "threadId": args.thread_id, "input": [{"type": "text", "text": args.message}],
                    "model": args.model, "effort": args.effort
                }),
            )
            .await
    }

    async fn get_status(&self, args: StatusArgs) -> Result<Value> {
        let history = self.client.call("thread/turns/list", json!({
            "threadId": args.thread_id, "limit": 1, "sortDirection": "desc", "itemsView": "full"
        })).await?;
        // Read runtime state after history: another client can start a turn
        // between requests, and partial history alone looks interrupted.
        let mut metadata = self
            .client
            .call("thread/read", json!({"threadId": args.thread_id}))
            .await?;
        if metadata["thread"]["status"]["type"] != "notLoaded" {
            // Refresh this connection's live snapshot after another client has
            // advanced the thread. This subscribes without starting generation.
            metadata = self
                .client
                .call(
                    "thread/resume",
                    json!({"threadId": args.thread_id, "excludeTurns": true}),
                )
                .await?;
        }
        let saved = history["data"]
            .as_array()
            .and_then(|turns| turns.first())
            .cloned();
        let latest_turn = merge_live_turn(
            saved,
            self.client.live_turn(&args.thread_id).await,
            &metadata["thread"]["status"],
        );
        let mut status = metadata["thread"]["status"].clone();
        if latest_turn
            .as_ref()
            .is_some_and(|turn| turn["status"] == "inProgress")
        {
            status = json!({"type": "active", "activeFlags": status["activeFlags"].as_array().cloned().unwrap_or_default()});
        }
        Ok(json!({
            "thread_id": args.thread_id, "status": status,
            "model": metadata["thread"]["model"], "model_provider": metadata["thread"]["modelProvider"],
            "latest_turn": latest_turn,
            "interactive_requests": self.client.interactive_requests(&args.thread_id).await,
            "terminal_command": self.terminal_command(&args.thread_id)
        }))
    }

    fn terminal_command(&self, thread_id: &str) -> String {
        format!(
            "codex --remote {} --cd \"$PWD\" --no-alt-screen resume {}",
            shell_quote(&self.remote),
            shell_quote(thread_id)
        )
    }
}

fn merge_live_turn(saved: Option<Value>, live: Option<Value>, status: &Value) -> Option<Value> {
    match (saved, live) {
        (Some(mut saved), Some(live)) if saved["id"] == live["id"] => {
            let items = saved["items"].clone();
            saved = live;
            if saved["items"]
                .as_array()
                .is_some_and(|items| items.is_empty())
            {
                saved["items"] = items;
            }
            Some(saved)
        }
        (None, live) => live,
        (Some(mut saved), _) => {
            // Partial persisted turns are reconstructed as interrupted by the
            // history reader. The shared server's runtime status takes precedence.
            if status["type"] == "active" {
                saved["status"] = json!("inProgress");
            }
            Some(saved)
        }
    }
}

fn shell_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

pub fn tools() -> Vec<Tool> {
    let string = json!({"type": "string"});
    let limit = json!({"type": "integer", "minimum": 1, "maximum": 100});
    [
        ("codex_list_sessions", "List saved Codex sessions, newest updated first. Includes CLI, exec, app-server and editor sessions across providers. Runtime status refers to this shared app-server; notLoaded does not mean an unrelated Codex process is idle. Use nextCursor to page.", json!({"cursor": string, "limit": limit, "cwd": string, "search": string, "provider": string, "archived": {"type": "boolean"}}), vec![], true),
        ("codex_read_session", "Read session metadata and a page of turns with full items (messages, commands, file changes). Newest turns first; history.nextCursor loads older turns. Does not start generation.", json!({"thread_id": string, "cursor": string, "limit": limit}), vec!["thread_id"], true),
        ("codex_create_session", "Create a persistent Codex session in an absolute project directory. Always uses the LiteLLM API-key provider and the shared server's model and permission settings. Does not send a prompt. Returns a terminal_command to attach to this same session.", json!({"cwd": string, "model": string, "name": string}), vec!["cwd"], false),
        ("codex_send_message", "Resume a session using the LiteLLM API-key provider and send a message, including sessions originally created with a personal-account provider. Returns immediately with the turn; poll codex_get_status for completion and errors. Input to an already running turn steers that turn. Do not use to take over a session executing in a separate, non-shared process. Model/effort overrides apply to new turns.", json!({"thread_id": string, "message": string, "model": string, "effort": string}), vec!["thread_id", "message"], false),
        ("codex_get_status", "Read runtime status and the latest turn, including output and failure details. idle alone does not imply success: inspect latest_turn.status (completed/failed/interrupted). notLoaded means this shared server has not loaded the session. Use terminal_command for human interaction.", json!({"thread_id": string}), vec!["thread_id"], true),
    ].into_iter().map(|(name, description, properties, required, read_only)| {
        Tool::new(name, description, json!({"type": "object", "properties": properties, "required": required, "additionalProperties": false}).as_object().unwrap().clone())
            .with_annotations(ToolAnnotations::new().read_only(read_only))
    }).collect()
}

impl ServerHandler for Provider {
    fn get_info(&self) -> ServerConfig {
        ServerConfig::new(ServerCapabilities::builder().enable_tools().build()).with_server_info(
            Implementation::new("codex-sessions", env!("CARGO_PKG_VERSION")),
        )
    }

    async fn list_tools(
        &self,
        _: Option<PaginatedRequestParams>,
        _: RequestContext<RoleServer>,
    ) -> Result<ListToolsResult, ErrorData> {
        Ok(ListToolsResult::with_all_items(tools()))
    }

    async fn call_tool(
        &self,
        request: CallToolRequestParams,
        _: RequestContext<RoleServer>,
    ) -> Result<CallToolResponse, ErrorData> {
        let arguments = Value::Object(request.arguments.unwrap_or_default());
        let result = match self.dispatch(&request.name, arguments).await {
            Ok(value) => {
                let mut result =
                    CallToolResult::success(vec![ContentBlock::text(value.to_string())]);
                result.structured_content = Some(value);
                result
            }
            Err(error) => CallToolResult::error(vec![ContentBlock::text(format!("{error:#}"))]),
        };
        Ok(result.into())
    }
}
