# Market Defaults, `shm_dump_all` Presets, and Capacity Constraints

Reference for `market-infra-deploy` Steps 2–3. When schema details or edge cases are needed, verify against `<repo>/docs/behavior-contracts/runtime-deployment-config.md` and `<repo>/src/core/runtime/runtime_config.cpp`.

## 1. Recommended lowest-latency per-market defaults

Default path count: **4 paths** per stream (JSON, SBE, and FIX). All market streams use `CountRotatePolicy`; all private streams use `LatencyRotatePolicy`; all order streams use `LatWindowRotatePolicy`.

### Public Market (`[[app.ingress.market.<product>]]`)

| Product | Default symbols (100-pair pool) | BookTicker | Trade | OrderBook (`level_depth`) | Colo route (if available) | Special notes |
|---|---:|---|---|---|---|---|
| `bn_spot` | 100 | `ws_sbe` 4p + `fix_sbe` 4p | `ws_sbe` 4p + `fix_sbe` 4p | `ws_sbe` 4p (`source="self_built"`, 100 levels) | — | Requires `auth_account_id` for SBE/FIX |
| `bn_swap` | 100 | `ws_json` 4p | `ws_json` 4p | `ws_json` 4p (`source="self_built"`, 100 levels) | — | 0ms diff depth + REST snapshot |
| `okx_spot` | 90 | `ws_sbe` 4p (`bbo-tbt`) | `ws_sbe` 4p (`trades`) | `ws_sbe` 4p (`books-l2-tbt`, 100 levels) | `route = "colo_aws"` (AZ4 `awscolows-az4.okx.com`) | Requires `auth_account_id` (`market_auth`); single Trade protocol per product (`ws_sbe` or `ws_json`, never both); SBE `trades` beat JSON `trades-all` 99.99% with 1us `outTime` and 0 aggregation delay |
| `okx_swap` | 100 | `ws_sbe` 4p (`bbo-tbt`) | `ws_sbe` 4p (`trades`) | `ws_sbe` 4p (`books-l2-tbt`, 100 levels) | `route = "colo_aws"` (AZ4 `awscolows-az4.okx.com`) | Same as `okx_spot` |
| `bitget_swap` | 97 | `ws_sbe` 4p (`books1`) | `ws_sbe` 4p (`publicTrade`) | `ws_sbe` 4p (`books50`, `depth_source="native"`, 50 levels) | `route = "lola_a"` | VIP public SBE endpoint |
| `bybit_linear` | 100 (split 2×50) | `ws_json` 4p + 4p (`orderbook.1`) | `ws_json` 4p + 4p (`publicTrade`) | `ws_json` 4p + 4p (`channel="orderbook.50"`, 50 levels) | — | Split 100 symbols into 2 interleaved 50-symbol groups to cap per-connection load |
| `gate_swap` | 99 | `ws_sbe` 4p (`futures.book_ticker`) | `ws_sbe` 4p (`futures.trades`) | `ws_sbe` 4p (`futures.obu` 50 levels, `depth_source="native"`) | — | Public SBE on `/v4/ws/usdt/sbe` |

### Order & Private (`[[app.ingress.order.<product>]]` & `[[app.ingress.private.<product>.exchange]]`)

| Product | Order protocol (4p/NIC) | Private protocol (4p/NIC each) | Colo route | Secondary egress (`ens9`)? | Notes |
|---|---|---|---|---|---|
| `bn_spot` | `ws_json` (Ed25519) | `ws_json` + `ws_sbe` + `fix_sbe` (12p/NIC) | — | Yes | Multi-protocol private race |
| `bn_swap` | `ws_json` (Ed25519) | `ws_json` (`ORDER_TRADE_UPDATE` + `TRADE_LITE`) | — | Yes | Requires `listen_key` credential |
| `okx_spot` | `ws_json` (HMAC) | `ws_json` (`orders` + `fills`) | `colo_aws` (AZ4) | No (colo NIC only) | `trade_mode = "cross"`, `auto_borrow = false` |
| `okx_swap` | `ws_json` (HMAC) | `ws_json` (`orders` + `fills`) | `colo_aws` (AZ4) | No (colo NIC only) | `net_mode` / one-way |
| `bitget_swap` | `ws_json` (HMAC) | `ws_json` (`order` + `fast-fill`) | `lola_a` | No (colo NIC only) | Set `[app.rate_limit.bitget]` for VIP accounts (e.g. `600`) |
| `bybit_linear` | `ws_json` (HMAC) | `ws_json` (`order.linear` + `execution.linear` + `execution.fast.linear`) | — | Yes | `position_mode = "one_way"`, `receive_window_ms = 5000` |
| `gate_swap` | `ws_json` (HMAC-SHA512) | `ws_sbe` (`futures.orders` + `futures.usertrades`) | — | Yes | `position_mode = "one_way"` |

## 2. `shm_dump_all` presets

### Preset A — Lossless mode (**Recommended default**)
- **Stream `publish`**: set `publish = "both"` on all enabled `book_ticker`, `trade`, and `level_depth` streams across all markets (strategies read Boards; `shm_dump_all` drains lossless Rings).
- **`[app.dump]` selection**:
  - `self_built_inputs = true` (when `bn_spot` or `bn_swap` `self_built` depth is enabled).
  - `market`: for every enabled market include `<prod>.book_ticker`, `<prod>.trade`, and `<prod>.self_built_depth_ring` (BN) or `<prod>.native_depth_ring` (OKX/Bitget/Bybit/Gate).
  - `private`: every enabled product.
  - `order`: every enabled product's `<prod>.ack`, `<prod>.probe_ack`, `<prod>.rate_limit` (where supported), plus `trigger_to_ack`.
- **CPU & polling**:
  - Dedicated isolated non-zero CPU available: `cpu = <dedicated_non_zero_cpu>`, `poll_interval_us = 0`, `writer_cpu = <support_cpu>`, `log_cpu = <support_cpu>`.
  - Cores tight: `cpu = <support_cpu>`, `poll_interval_us = 10`, `writer_cpu = <support_cpu>`, `log_cpu = <support_cpu>`.
- **Rotation**: `rotate_minutes = 60`, `retention_hours = 4`.

### Preset B — Lightweight mode (optional when SHM memory or cores are tight)
- **Stream `publish`**: `book_ticker` = `"board"`, `level_depth` = `"board"`, `trade` = `"both"` (or `"ring"` if no strategy reads `TradeBoard`).
- **`[app.dump]` selection**: `<prod>.book_ticker`, `<prod>.trade`, `<prod>.self_built_depth` / `<prod>.native_depth` (Board sampling instead of Ring).
- **CPU & polling**: `cpu = <support_cpu>` (never CPU 0), `poll_interval_us = 10`, `writer_cpu = <support_cpu>`, `log_cpu = <support_cpu>`.
- **Trade-off to state explicitly**: saves ~100 MiB/market of Depth Ring SHM, but rapid updates within one poll interval overwrite on Board (lossy under bursts).

## 3. Hard hardware, CPU, and config constraints

Verify every item before running `jt_runtime_plan`:
1. **CPU 0 is OS-only**: assign zero `market_infra` threads (`rx_cpu`, `control_cpu`, `support_cpu`, `primary_cpu`, `probe.cpu`, `dump.cpu`, `dump.writer_cpu`, `dump.log_cpu`) to CPU 0.
2. **Exclusive RX cores**: every `[[app.ingress]]` gets its own exclusive `rx_cpu`, never colliding with strategy/factor cores or `support_cpu`.
3. **Per-ingress path limit**: `jt_trading_all` / BN ingress total paths `<= 128`; single non-BN exchange market ingress `<= 64`.
4. **Full probe coverage**: every `(product, account_id, nic)` order egress has a matching `[[app.probe]]` (multi-NIC exchanges explicitly set `nic`; `symbol = "AAVE/USDT"`, `notional = "10.00"`, `cpu = <support_cpu>`).
5. **Single trade/depth protocol on OKX**: each of `okx_spot` and `okx_swap` selects one `trade` protocol (`ws_sbe` or `ws_json`) and one `level_depth` protocol (`ws_sbe` or `ws_json`).
6. **Consistent `publish` mode per `(product, stream_type)`**: multi-protocol streams on the same product (e.g. `bn_spot` `ws_sbe` + `fix_sbe` `book_ticker`) share the same `publish` value.
7. **NIC separation**: on a 3-DPDK-NIC host (e.g. `ens6`, `ens8`, `ens9` + `ens5` mgmt), keep `ens6` for primary trading (split `ens6-order` and `ens6-private` on separate queues/CPUs) + colo markets (OKX/Bitget) + Gate/Bybit markets; `ens8` for BN market; `ens9` for secondary BN/Bybit/Gate trading egress. Adapt proportionally when the host has fewer NICs.
8. **Hot vs Cold cutover**: preserve all running `shm-*` creators on normal upgrades; only perform a cold cutover when SHM ABI or `ServiceHealthBoard` layout changes, and never remove strategy-owned SHM segments.
