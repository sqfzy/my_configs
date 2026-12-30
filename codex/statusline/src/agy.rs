use std::path::{Path, PathBuf};
use std::time::Duration;

use eyre::{Result, WrapErr};
use prost::Message;
use rusqlite::{Connection, OpenFlags};
use serde_json::Value;

use crate::{statusline, telemetry::RequestMetrics};

pub fn run() -> Result<()> {
    let state: Value = serde_json::from_reader(std::io::stdin().lock())
        .wrap_err("read Antigravity statusline state")?;
    let metrics = conversation_metrics(&state).unwrap_or_else(|error| {
        tracing::warn!(%error, "Antigravity request metrics unavailable");
        None
    });
    println!(
        "{}",
        statusline::render_metrics(metrics.as_ref()).join(statusline::SEPARATOR)
    );
    Ok(())
}

fn conversation_metrics(state: &Value) -> Result<Option<RequestMetrics>> {
    let Some(id) = state["conversation_id"]
        .as_str()
        .filter(|id| !id.is_empty())
    else {
        return Ok(None);
    };
    let database = PathBuf::from(std::env::var("HOME")?)
        .join(".gemini/antigravity-cli/conversations")
        .join(format!("{id}.db"));
    read_metrics(&database)
}

fn read_metrics(database: &Path) -> Result<Option<RequestMetrics>> {
    if !database.is_file() {
        return Ok(None);
    }
    let connection = Connection::open_with_flags(
        database,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .wrap_err("open Antigravity conversation metrics")?;
    connection.busy_timeout(Duration::from_millis(100))?;
    let mut query = connection.prepare("SELECT data FROM gen_metadata ORDER BY idx DESC")?;
    let rows = query.query_map([], |row| row.get::<_, Vec<u8>>(0))?;
    for row in rows {
        let metadata = GeneratorMetadata::decode(row?.as_slice())
            .wrap_err("decode Antigravity generation metadata")?;
        if let Some(chat) = metadata.chat_model
            && let Some(metrics) = chat.metrics()?
        {
            return Ok(Some(metrics));
        }
    }
    Ok(None)
}

// AGY 1.5.18 stores native per-request timings in CortexStepGeneratorMetadata.
// Decode the numeric fields needed here and let prost skip the prompt fields.
#[derive(Message)]
struct GeneratorMetadata {
    #[prost(message, optional, tag = "1")]
    chat_model: Option<ChatModelMetadata>,
}

#[derive(Message)]
struct ChatModelMetadata {
    #[prost(message, optional, tag = "4")]
    usage: Option<ModelUsage>,
    #[prost(message, optional, tag = "11")]
    time_to_first_token: Option<prost_types::Duration>,
    #[prost(message, optional, tag = "12")]
    streaming_duration: Option<prost_types::Duration>,
}

#[derive(Message)]
struct ModelUsage {
    #[prost(uint64, tag = "3")]
    output_tokens: u64,
}

impl ChatModelMetadata {
    fn metrics(self) -> Result<Option<RequestMetrics>> {
        let (Some(usage), Some(ttft), Some(streaming)) = (
            self.usage,
            self.time_to_first_token,
            self.streaming_duration,
        ) else {
            return Ok(None);
        };
        let ttft = Duration::try_from(ttft)?;
        let streaming = Duration::try_from(streaming)?;
        let elapsed_ns = u64::try_from((ttft + streaming).as_nanos())?;
        if elapsed_ns == 0 {
            return Ok(None);
        }
        Ok(Some(RequestMetrics {
            output_tokens: usage.output_tokens,
            elapsed_ns,
            ttft_ms: Some(u64::try_from(ttft.as_millis())?),
        }))
    }
}

#[cfg(test)]
#[path = "agy_tests.rs"]
mod tests;
