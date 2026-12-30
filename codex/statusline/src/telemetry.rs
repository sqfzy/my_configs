use std::collections::{HashMap, VecDeque};

use serde_json::Value;

const PENDING_LIMIT: usize = 512;

#[derive(Clone, Debug)]
pub struct RequestMetrics {
    pub output_tokens: u64,
    pub elapsed_ns: u64,
    pub ttft_ms: Option<u64>,
}

#[derive(Default)]
pub struct Telemetry {
    sampling: VecDeque<Sampling>,
    starts: VecDeque<RequestStart>,
    usage: VecDeque<Usage>,
    completions: VecDeque<Completion>,
    latest: HashMap<String, LatestRequest>,
}

struct LatestRequest {
    ended_ns: u64,
    metrics: RequestMetrics,
}

struct Sampling {
    thread: String,
    trace: String,
    parent: String,
    start: u64,
    end: u64,
}

struct RequestStart {
    trace: String,
    parent: String,
    time: u64,
}

struct Usage {
    trace: String,
    start: u64,
    end: u64,
    output_tokens: u64,
}

struct Completion {
    thread: String,
    time: u64,
    output_tokens: u64,
    ttft_ms: Option<u64>,
}

impl Telemetry {
    pub fn latest(&self, thread: &str) -> Option<&RequestMetrics> {
        self.latest.get(thread).map(|latest| &latest.metrics)
    }

    pub fn receive_logs(&mut self, body: &Value) {
        for record in records(body, "resourceLogs", "scopeLogs", "logRecords") {
            if text_attribute(record, "event.name") != Some("codex.sse_event")
                || text_attribute(record, "event.kind") != Some("response.completed")
            {
                continue;
            }
            if let Some(completion) = Completion::from_record(record) {
                push_pending(&mut self.completions, completion);
            }
        }
        self.update_latest();
    }

    pub fn receive_traces(&mut self, body: &Value) {
        for span in records(body, "resourceSpans", "scopeSpans", "spans") {
            match span["name"].as_str() {
                Some("codex.sampling") => {
                    if let Some(sampling) = Sampling::from_span(span) {
                        push_pending(&mut self.sampling, sampling);
                    }
                }
                Some("stream_request") => {
                    if let Some(start) = RequestStart::from_span(span) {
                        push_pending(&mut self.starts, start);
                    }
                }
                _ => {}
            }
            if let Some(usage) = Usage::from_span(span) {
                push_pending(&mut self.usage, usage);
            }
        }
        self.update_latest();
    }

    fn update_latest(&mut self) {
        for usage in &self.usage {
            let Some(sampling) = self.sampling.iter().find(|sampling| {
                sampling.trace == usage.trace
                    && sampling.start <= usage.start
                    && usage.end <= sampling.end
            }) else {
                continue;
            };
            let Some(start) = self
                .starts
                .iter()
                .filter(|start| {
                    start.trace == usage.trace
                        && start.parent == sampling.parent
                        && sampling.start <= start.time
                        && start.time <= usage.start
                })
                .max_by_key(|start| start.time)
            else {
                continue;
            };
            let Some(elapsed_ns) = usage.end.checked_sub(start.time).filter(|time| *time > 0)
            else {
                continue;
            };
            // Logs and spans are exported independently. Join their source timestamps,
            // so collector arrival order and tool execution do not affect the rate.
            let completion = self
                .completions
                .iter()
                .filter(|completion| {
                    completion.thread == sampling.thread
                        && completion.output_tokens == usage.output_tokens
                        && start.time <= completion.time
                        && completion.time <= usage.end
                })
                .max_by_key(|completion| completion.time);
            let metrics = RequestMetrics {
                output_tokens: usage.output_tokens,
                elapsed_ns,
                ttft_ms: completion.and_then(|completion| completion.ttft_ms),
            };
            let latest = self
                .latest
                .entry(sampling.thread.clone())
                .or_insert_with(|| LatestRequest {
                    ended_ns: usage.end,
                    metrics: metrics.clone(),
                });
            if usage.end > latest.ended_ns {
                latest.ended_ns = usage.end;
                latest.metrics = metrics;
            } else if usage.end == latest.ended_ns {
                latest.metrics.ttft_ms = metrics.ttft_ms.or(latest.metrics.ttft_ms);
            }
        }
    }
}

impl Sampling {
    fn from_span(span: &Value) -> Option<Self> {
        Some(Self {
            thread: text_attribute(span, "conversation.id")?.to_owned(),
            trace: span["traceId"].as_str()?.to_owned(),
            parent: span["parentSpanId"].as_str()?.to_owned(),
            start: unsigned(&span["startTimeUnixNano"])?,
            end: unsigned(&span["endTimeUnixNano"])?,
        })
    }
}

impl RequestStart {
    fn from_span(span: &Value) -> Option<Self> {
        Some(Self {
            trace: span["traceId"].as_str()?.to_owned(),
            parent: span["parentSpanId"].as_str()?.to_owned(),
            time: unsigned(&span["startTimeUnixNano"])?,
        })
    }
}

impl Usage {
    fn from_span(span: &Value) -> Option<Self> {
        Some(Self {
            trace: span["traceId"].as_str()?.to_owned(),
            start: unsigned(&span["startTimeUnixNano"])?,
            end: unsigned(&span["endTimeUnixNano"])?,
            output_tokens: unsigned(attribute(span, "gen_ai.usage.output_tokens")?)?,
        })
    }
}

impl Completion {
    fn from_record(record: &Value) -> Option<Self> {
        // Codex 0.172 exports timeUnixNano as zero and sets observedTimeUnixNano.
        let time = unsigned(&record["timeUnixNano"])
            .filter(|time| *time > 0)
            .or_else(|| unsigned(&record["observedTimeUnixNano"]))?;
        Some(Self {
            thread: text_attribute(record, "conversation.id")?.to_owned(),
            time,
            output_tokens: unsigned(attribute(record, "output_token_count")?)?,
            ttft_ms: attribute(record, "ttft_ms").and_then(unsigned),
        })
    }
}

fn records<'a>(
    body: &'a Value,
    resources: &'a str,
    scopes: &'a str,
    items: &'a str,
) -> impl Iterator<Item = &'a Value> {
    body[resources]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(move |resource| resource[scopes].as_array().into_iter().flatten())
        .flat_map(move |scope| scope[items].as_array().into_iter().flatten())
}

fn attribute<'a>(record: &'a Value, name: &str) -> Option<&'a Value> {
    let attribute = record["attributes"]
        .as_array()?
        .iter()
        .find(|attribute| attribute["key"] == name)?;
    let value = &attribute["value"];
    value.get("stringValue").or_else(|| value.get("intValue"))
}

fn text_attribute<'a>(record: &'a Value, name: &str) -> Option<&'a str> {
    attribute(record, name)?.as_str()
}

fn unsigned(value: &Value) -> Option<u64> {
    value.as_u64().or_else(|| value.as_str()?.parse().ok())
}

fn push_pending<T>(pending: &mut VecDeque<T>, item: T) {
    pending.push_back(item);
    if pending.len() > PENDING_LIMIT {
        pending.pop_front();
    }
}

#[cfg(test)]
#[path = "telemetry_tests.rs"]
mod tests;
