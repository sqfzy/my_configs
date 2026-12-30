use rmcp::{
    ErrorData, RoleServer, ServerHandler,
    model::{
        CallToolRequestParams, CallToolResponse, CallToolResult, ContentBlock, Implementation,
        ListResourcesResult, ListToolsResult, PaginatedRequestParams, ReadResourceRequestParams,
        ReadResourceResponse, ReadResourceResult, Resource, ResourceContents, ServerCapabilities,
        ServerConfig, Tool, ToolAnnotations,
    },
    service::RequestContext,
};
use serde_json::json;

use crate::statusline;

const RESOURCE_URI: &str = "ui://codex-metrics/statusline";
const STATE_META: &str = "com.openai/codex-statusline-state";

pub struct StatuslineProvider(pub reqwest::Client);

impl StatuslineProvider {
    async fn fetch_tree(
        &self,
        snapshot: &serde_json::Value,
    ) -> Result<serde_json::Value, reqwest::Error> {
        self.0
            .post("http://127.0.0.1:4318/statusline")
            .json(snapshot)
            .send()
            .await?
            .error_for_status()?
            .json()
            .await
    }
}

impl ServerHandler for StatuslineProvider {
    fn get_info(&self) -> ServerConfig {
        ServerConfig::new(
            ServerCapabilities::builder()
                .enable_resources()
                .enable_tools()
                .build(),
        )
        .with_server_info(Implementation::new(
            "codex-statusline",
            env!("CARGO_PKG_VERSION"),
        ))
    }

    async fn list_tools(
        &self,
        _request: Option<PaginatedRequestParams>,
        _context: RequestContext<RoleServer>,
    ) -> Result<ListToolsResult, ErrorData> {
        let tool = Tool::new(
            "statusline",
            "Codex statusline with request throughput, TTFT, and output tokens.",
            json!({"type": "object", "properties": {}})
                .as_object()
                .unwrap()
                .clone(),
        )
        .with_title("Codex Request Metrics")
        .with_annotations(ToolAnnotations::new().read_only(true))
        .with_meta(
            json!({
                "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": RESOURCE_URI}]}
            })
            .as_object()
            .unwrap()
            .clone()
            .into(),
        );
        Ok(ListToolsResult::with_all_items(vec![tool]))
    }

    async fn call_tool(
        &self,
        request: CallToolRequestParams,
        _context: RequestContext<RoleServer>,
    ) -> Result<CallToolResponse, ErrorData> {
        if request.name != "statusline" {
            return Err(ErrorData::invalid_params("Unknown tool", None));
        }
        Ok(CallToolResult::success(vec![ContentBlock::text(
            "Codex reads ui://codex-metrics/statusline automatically using the displayed thread state.",
        )]).into())
    }

    async fn list_resources(
        &self,
        _request: Option<PaginatedRequestParams>,
        _context: RequestContext<RoleServer>,
    ) -> Result<ListResourcesResult, ErrorData> {
        Ok(ListResourcesResult::with_all_items(vec![
            Resource::new(RESOURCE_URI, "Codex Request Metrics").with_mime_type("application/json"),
        ]))
    }

    async fn read_resource(
        &self,
        request: ReadResourceRequestParams,
        context: RequestContext<RoleServer>,
    ) -> Result<ReadResourceResponse, ErrorData> {
        if request.uri != RESOURCE_URI {
            return Err(ErrorData::invalid_params("Unknown resource", None));
        }
        let snapshot = context
            .meta
            .get(STATE_META)
            .ok_or_else(|| ErrorData::invalid_params("Missing Codex statusline state", None))?;
        // Codex stops polling after a resource error. Keep a valid footer while
        // the collector restarts, so the next poll can recover automatically.
        let tree = self.fetch_tree(snapshot).await.unwrap_or_else(|error| {
            tracing::warn!(%error, "Codex telemetry unavailable");
            json!(statusline::render(snapshot, None))
        });
        let content = ResourceContents::text(tree.to_string(), RESOURCE_URI)
            .with_mime_type("application/json");
        Ok(ReadResourceResult::new(vec![content]).into())
    }
}
