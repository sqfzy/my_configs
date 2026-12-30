mod agy;
mod provider;
mod statusline;
mod telemetry;

use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::{
    Json, Router, extract::DefaultBodyLimit, extract::State, http::StatusCode, routing::get,
    routing::post,
};
use eyre::{Result, WrapErr, bail};
use rmcp::ServiceExt;
use serde_json::{Value, json};

type SharedTelemetry = Arc<Mutex<telemetry::Telemetry>>;

fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_ansi(false)
        .with_max_level(tracing::Level::WARN)
        .with_writer(std::io::stderr)
        .init();
    match std::env::args().nth(1).as_deref() {
        None => serve_telemetry(),
        Some("--stdio") => serve_provider(),
        Some("--agy") => agy::run(),
        Some(_) => bail!("usage: codex-statusline [--stdio | --agy]"),
    }
}

#[tokio::main]
async fn serve_provider() -> Result<()> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_millis(700))
        .no_proxy()
        .build()?;
    provider::StatuslineProvider(client)
        .serve(rmcp::transport::stdio())
        .await
        .wrap_err("initialize Codex statusline MCP provider")?
        .waiting()
        .await
        .wrap_err("serve Codex statusline MCP provider")?;
    Ok(())
}

#[tokio::main]
async fn serve_telemetry() -> Result<()> {
    let telemetry = SharedTelemetry::default();
    let app = Router::new()
        .route("/health", get(|| async { "ok" }))
        .route("/v1/logs", post(receive_logs))
        .route("/v1/traces", post(receive_traces))
        .route("/statusline", post(read_statusline))
        .layer(DefaultBodyLimit::max(16 * 1024 * 1024))
        .with_state(telemetry);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:4318")
        .await
        .wrap_err("bind Codex telemetry and statusline server")?;
    axum::serve(listener, app)
        .await
        .wrap_err("serve statusline")
}

async fn read_statusline(
    State(telemetry): State<SharedTelemetry>,
    Json(snapshot): Json<Value>,
) -> Result<Json<Value>, StatusCode> {
    let thread = snapshot["thread"]["id"]
        .as_str()
        .ok_or(StatusCode::BAD_REQUEST)?;
    let telemetry = telemetry.lock().unwrap();
    Ok(Json(json!(statusline::render(
        &snapshot,
        telemetry.latest(thread)
    ))))
}

async fn receive_logs(
    State(telemetry): State<SharedTelemetry>,
    Json(body): Json<Value>,
) -> Json<Value> {
    telemetry.lock().unwrap().receive_logs(&body);
    Json(json!({}))
}

async fn receive_traces(
    State(telemetry): State<SharedTelemetry>,
    Json(body): Json<Value>,
) -> Json<Value> {
    telemetry.lock().unwrap().receive_traces(&body);
    Json(json!({}))
}
