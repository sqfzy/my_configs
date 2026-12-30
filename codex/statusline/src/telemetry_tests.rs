use serde_json::{Value, json};

use super::Telemetry;

fn traces(thread: &str, trace: &str, start: u64, end: u64, output: u64) -> Value {
    json!({"resourceSpans": [{"scopeSpans": [{"spans": [
        {
            "name": "codex.sampling", "traceId": trace, "parentSpanId": "request-parent",
            "startTimeUnixNano": start.to_string(), "endTimeUnixNano": end.to_string(),
            "attributes": [{"key": "conversation.id", "value": {"stringValue": thread}}]
        },
        {
            "name": "stream_request", "traceId": trace, "parentSpanId": "request-parent",
            "startTimeUnixNano": start.to_string()
        },
        {
            "name": "handle_responses", "traceId": trace,
            "startTimeUnixNano": (end - 1).to_string(), "endTimeUnixNano": end.to_string(),
            "attributes": [{"key": "gen_ai.usage.output_tokens", "value": {"intValue": output.to_string()}}]
        }
    ]}]}]})
}

fn logs(thread: &str, time: u64, output: u64, ttft: u64) -> Value {
    json!({"resourceLogs": [{"scopeLogs": [{"logRecords": [{
        "timeUnixNano": "0", "observedTimeUnixNano": time.to_string(),
        "attributes": [
            {"key": "event.name", "value": {"stringValue": "codex.sse_event"}},
            {"key": "event.kind", "value": {"stringValue": "response.completed"}},
            {"key": "conversation.id", "value": {"stringValue": thread}},
            {"key": "output_token_count", "value": {"stringValue": output.to_string()}},
            {"key": "ttft_ms", "value": {"intValue": ttft.to_string()}}
        ]
    }]}]}]})
}

#[test]
fn joins_independent_exports_in_either_order() {
    for logs_first in [true, false] {
        let mut telemetry = Telemetry::default();
        let spans = traces("thread-a", "trace-a", 1_000_000_000, 3_000_000_000, 172);
        let events = logs("thread-a", 2_999_999_999, 172, 900);
        if logs_first {
            telemetry.receive_logs(&events);
            telemetry.receive_traces(&spans);
        } else {
            telemetry.receive_traces(&spans);
            assert_eq!(telemetry.latest("thread-a").unwrap().ttft_ms, None);
            telemetry.receive_logs(&events);
        }
        let metrics = telemetry.latest("thread-a").unwrap();
        assert_eq!(metrics.output_tokens, 172);
        assert_eq!(metrics.elapsed_ns, 2_000_000_000);
        assert_eq!(metrics.ttft_ms, Some(900));
        telemetry.completions.clear();
        telemetry.receive_logs(&json!({}));
        assert_eq!(telemetry.latest("thread-a").unwrap().ttft_ms, Some(900));
    }
}

#[test]
fn isolates_overlapping_conversations() {
    let mut telemetry = Telemetry::default();
    telemetry.receive_traces(&traces("thread-a", "trace-a", 1_000, 4_000, 10));
    telemetry.receive_traces(&traces("thread-b", "trace-b", 1_000, 4_000, 10));
    telemetry.receive_logs(&logs("thread-b", 3_999, 10, 800));
    telemetry.receive_logs(&logs("thread-a", 3_999, 10, 200));
    assert_eq!(telemetry.latest("thread-a").unwrap().ttft_ms, Some(200));
    assert_eq!(telemetry.latest("thread-b").unwrap().ttft_ms, Some(800));
    assert!(telemetry.latest("thread-c").is_none());
}

#[test]
fn older_exports_and_warmup_do_not_replace_latest_request() {
    let mut telemetry = Telemetry::default();
    telemetry.receive_logs(&logs("thread-a", 500, 0, 0));
    telemetry.receive_traces(&traces("thread-a", "trace-new", 10_000, 12_000, 200));
    telemetry.receive_traces(&traces("thread-a", "trace-old", 1_000, 4_000, 100));
    telemetry.receive_logs(&logs("thread-a", 3_999, 100, 200));
    let metrics = telemetry.latest("thread-a").unwrap();
    assert_eq!(metrics.output_tokens, 200);
    assert_eq!(metrics.ttft_ms, None);
}

#[test]
fn joins_fragments_across_batches_and_excludes_tool_time() {
    let mut telemetry = Telemetry::default();
    let mut export = traces("thread-a", "trace-a", 1_000, 4_000, 100);
    let spans = export["resourceSpans"][0]["scopeSpans"][0]["spans"]
        .as_array_mut()
        .unwrap();
    spans[1]["startTimeUnixNano"] = json!("2000");
    let usage = spans.pop().unwrap();
    telemetry.receive_traces(&export);
    assert!(telemetry.latest("thread-a").is_none());
    telemetry.receive_traces(&json!({"resourceSpans": [{"scopeSpans": [{"spans": [usage]}]}]}));
    assert_eq!(telemetry.latest("thread-a").unwrap().elapsed_ns, 2_000);
    // A later request after a long tool call gets its own request start.
    telemetry.receive_traces(&traces("thread-a", "trace-a", 100_000, 102_000, 200));
    assert_eq!(telemetry.latest("thread-a").unwrap().elapsed_ns, 2_000);
    let mut invalid = traces("thread-a", "trace-b", 200_000, 200_000, 20);
    invalid["resourceSpans"][0]["scopeSpans"][0]["spans"][2]["startTimeUnixNano"] = json!("200000");
    telemetry.receive_traces(&invalid);
    assert_eq!(telemetry.latest("thread-a").unwrap().output_tokens, 200);
}

#[test]
fn renders_existing_fields_and_latest_request_metrics() {
    let mut telemetry = Telemetry::default();
    telemetry.receive_traces(&traces(
        "thread-a",
        "trace-a",
        1_000_000_000,
        26_000_000_000,
        2150,
    ));
    telemetry.receive_logs(&logs("thread-a", 25_999_999_999, 2150, 900));
    let snapshot = json!({
        "config": {"statusline_items": ["model-with-reasoning", "current-dir", "context-used", "thread-title"]},
        "thread": {
            "id": "thread-a", "name": "Example session",
            "model": {"display_name": "gpt-6.2-sol", "reasoning_level": "high"},
            "workspace": {"cwd": "/workspace/my_configs"},
            "usage": {"context": {"used_percentage": 42}}
        }
    });
    let line = crate::statusline::render(&snapshot, telemetry.latest("thread-a"));
    assert!(line.starts_with("avg 86 tok/s \u{b7} TTFT 0.9s \u{b7} out 2.1k"));
    for expected in [
        "gpt-6.2-sol high",
        "my_configs",
        "42%",
        "Example session",
        "avg 86 tok/s",
        "TTFT 0.9s",
        "out 2.1k",
    ] {
        assert!(line.contains(expected), "Missing {expected} in {line}");
    }
    let initial = crate::statusline::render(&snapshot, None);
    assert!(initial.contains("avg -- tok/s"));
    assert!(initial.contains("TTFT --"));
    assert!(initial.contains("out --"));
}

#[test]
fn renders_compact_request_rates() {
    let snapshot = json!({"config": {"statusline_items": []}});
    for (output, elapsed_ns, expected) in [
        (0, 1_000_000_000, "avg 0 tok/s"),
        (172, 2_000_000_000, "avg 86 tok/s"),
        (999, 1_000_000_000, "avg 999 tok/s"),
        (1_000, 1_000_000_000, "avg 1.0k tok/s"),
        (21, 10_000_000, "avg 2.1k tok/s"),
        (999_900, 1_000_000_000, "avg 999.9k tok/s"),
        (1_000_000, 1_000_000_000, "avg 1.0m tok/s"),
        (1_200, 1_000_000, "avg 1.2m tok/s"),
    ] {
        let mut telemetry = Telemetry::default();
        telemetry.receive_traces(&traces(
            "thread-a",
            "trace-a",
            1_000_000_000,
            1_000_000_000 + elapsed_ns,
            output,
        ));
        let line = crate::statusline::render(&snapshot, telemetry.latest("thread-a"));
        assert!(line.starts_with(expected), "Expected {expected} in {line}");
    }
}
