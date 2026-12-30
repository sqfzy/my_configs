use std::path::Path;

use serde_json::Value;

use crate::telemetry::RequestMetrics;

pub(crate) const SEPARATOR: &str = " \u{b7} ";

pub fn render(snapshot: &Value, metrics: Option<&RequestMetrics>) -> String {
    let mut items = Vec::from(render_metrics(metrics));
    items.extend(
        snapshot["config"]["statusline_items"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|item| render_existing_item(item.as_str()?, &snapshot["thread"])),
    );
    items.join(SEPARATOR)
}

fn render_existing_item(item: &str, thread: &Value) -> Option<String> {
    match item {
        "model-with-reasoning" => {
            let model = &thread["model"];
            let mut name = model["display_name"].as_str()?.to_owned();
            if let Some(reasoning) = model["reasoning_level"].as_str() {
                name.push(' ');
                name.push_str(reasoning);
            }
            if let Some(tier) = model["service_tier_display_name"].as_str() {
                name.push(' ');
                name.push_str(&tier.to_lowercase());
            }
            Some(name)
        }
        "current-dir" => {
            let cwd = thread["workspace"]["cwd"].as_str()?;
            Some(directory_display(cwd))
        }
        "context-used" => {
            let used = thread["usage"]["context"]["used_percentage"].as_u64()?;
            Some(format!("Context {used}% used"))
        }
        "thread-title" => thread["name"]
            .as_str()
            .or_else(|| thread["id"].as_str())
            .map(str::to_owned),
        _ => None,
    }
}

fn directory_display(cwd: &str) -> String {
    if let Some(home) = std::env::var_os("HOME")
        && let Ok(relative) = Path::new(cwd).strip_prefix(home)
    {
        return if relative.as_os_str().is_empty() {
            "~".into()
        } else {
            format!("~/{}", relative.display())
        };
    }
    cwd.to_owned()
}

pub(crate) fn render_metrics(metrics: Option<&RequestMetrics>) -> [String; 3] {
    let Some(metrics) = metrics else {
        return ["avg -- tok/s".into(), "TTFT --".into(), "out --".into()];
    };
    let rate = metrics.output_tokens as f64 * 1_000_000_000.0 / metrics.elapsed_ns as f64;
    let ttft = match metrics.ttft_ms {
        Some(time) => format!("TTFT {:.1}s", time as f64 / 1000.0),
        None => "TTFT --".into(),
    };
    [
        format!("avg {} tok/s", compact_tokens(rate)),
        ttft,
        format!("out {}", compact_tokens(metrics.output_tokens as f64)),
    ]
}

fn compact_tokens(tokens: f64) -> String {
    if tokens >= 1_000_000.0 {
        format!("{:.1}m", tokens / 1_000_000.0)
    } else if tokens >= 1_000.0 {
        format!("{:.1}k", tokens / 1_000.0)
    } else {
        format!("{tokens:.0}")
    }
}
