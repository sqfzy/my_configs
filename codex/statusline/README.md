# Codex Statusline

为 Codex CLI 和 Antigravity CLI（`agy`）显示当前会话最近完成的一次模型请求的性能数据。

```text
avg 86 tok/s · TTFT 0.9s · out 2.1k · gpt-6.2-sol high · ~/work_space/my_configs · Context 42% used · Example session
```

## Codex 指标口径

三项指标排在前面，保证窄窗口优先显示速率、等待时间和输出量。其余字段沿用现有 `tui.status_line` 中四项配置的相对顺序，随可用宽度显示。

- `avg` 按接口报告的输出 token 数除以该次模型请求耗时计算，包含推理 token。计时从 `stream_request` span 开始，到收到包含使用量的完成事件结束，覆盖模型请求内的等待、推理和输出。
- `TTFT` 使用 Codex 的 `ttft_ms`。Codex 0.172.0 从响应流建立后开始计时，首次收到 `OutputItemAdded` 时记录，推理项也可能触发这个事件。
- `out` 是该次请求的输出 token 数，包含推理 token。

`avg` 与 `out` 共用十进制缩写，达到 1000 时使用 `k`，达到 1000000 时使用 `m`，缩写后保留一位小数。例如每秒 2100 个 token 显示为 `avg 2.1k tok/s`，每秒 120 万个 token 显示为 `avg 1.2m tok/s`。

本地服务接收 OTLP/HTTP JSON 日志和 traces，通过会话 ID、trace ID、父 span 和源时间戳关联请求。工具执行发生在模型请求之外的耗时单独处理。每次请求完成、遥测到达后自动更新，运行期间保留最近一次结果。

OTel 的异步批量导出会带来刷新延迟。每个会话的数据单独保存于服务内存。尚无采样的会话和服务重启后显示 `--`，完成一次新的模型请求后出现数据。接收服务短暂重启时，显示端保留现有字段并自动重试。

## Codex 本机运行

源码位于此目录，二进制安装到 `~/.local/bin/codex-statusline`。macOS LaunchAgent `com.sqfzy.codex-statusline` 登录后启动遥测接收服务，监听 `127.0.0.1:4318`。日志位于 `~/.codex/codex-statusline.log`。Codex 自动启动同一二进制的 `--stdio` 模式作为 MCP 显示端，向接收服务读取当前会话的数据。

检查服务并在修改源码后更新二进制。

```sh
curl --fail http://127.0.0.1:4318/health
cargo install --path . --root ~/.local --locked
launchctl kickstart -k "gui/$(id -u)/com.sqfzy.codex-statusline"
```

`~/.codex/config.toml` 中的相关设置如下。Codex CLI 读取新配置后启用状态栏。

```toml
[features]
tui_extensions_statusline = true

[tui]
status_line_provider = { server = "codex_metrics", tool = "statusline" }

[mcp_servers.codex_metrics]
command = "/Users/sqfzy/.local/bin/codex-statusline"
args = ["--stdio"]

[otel]
log_user_prompt = false
exporter = { otlp-http = { endpoint = "http://127.0.0.1:4318/v1/logs", protocol = "json" } }
trace_exporter = { otlp-http = { endpoint = "http://127.0.0.1:4318/v1/traces", protocol = "json" } }
```

实现使用 Codex 0.172.0 的实验性 MCP 状态栏接口，该版本要求显示端采用 stdio 传输。`resources/read` 中的 `com.openai/codex-statusline-state` 提供当前显示的会话信息，资源返回 `application/json` UI tree。升级 Codex 后可用测试和实际短请求检查接口兼容性。[Codex 遥测配置](https://learn.chatgpt.com/docs/config-file/config-advanced#observability-and-telemetry)

## Antigravity CLI

`agy` 通过原生状态栏命令调用同一二进制的 `--agy` 模式。测速单独显示一行，位于原生模式与模型信息下方。`~/.gemini/antigravity-cli/settings.json` 中的配置如下。

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Users/sqfzy/.local/bin/codex-statusline --agy",
    "enabled": true,
    "stack_with_default": true
  }
}
```

状态栏输入中的 `conversation_id` 对应 `~/.gemini/antigravity-cli/conversations/<conversation_id>.db`。程序以只读方式读取 `gen_metadata`，选择最近一次完成的模型请求，提取原生 `output_tokens`、`time_to_first_token` 和 `streaming_duration`。

```text
avg = output_tokens / (time_to_first_token + streaming_duration)
```

`out` 包含推理 token，`TTFT` 使用原生首 token 延迟。请求分别计时，数值沿用前面的十进制缩写。尚无完成请求时显示 `--`，恢复已有会话时会直接读取其最近一次请求的数据。当前数据库字段适配 AGY 1.5.18。

安装更新后的二进制后，重新启动 `agy` 即可读取状态栏配置。[AGY 状态栏接口](https://antigravity.google/docs/cli/statusline/)

## 验证

```sh
cargo test
cargo clippy --all-targets -- -D warnings
```

测试覆盖 Codex 日志与 spans 的乱序到达、会话隔离、工具执行间隔，以及 AGY 原生请求元数据、进行中的请求和并发写入。AGY 测试使用经过裁剪的原生 protobuf 样本，保留输出量和计时字段。
