---
name: market-infra-deploy
description: Interactive deployment planner and release operator for market_infra gateways on Linux hosts. Use when deploying a new market_infra node, updating or hot-switching runtime.toml markets/orders/private/probes/shm_dump_all, planning DPDK NIC and CPU isolation topology, or running release verification and rollback.
---

# market-infra-deploy

Guide the user from target-host facts and business requirements to a validated `runtime.toml`, a clean release cutover using existing repo tools, and full post-deploy acceptance.

Use only existing tools (`jt_runtime_plan`, `deploy/runtime/runtime_release.py`, `systemctl`, and simple commands). Keep credentials, API secrets, SSH passwords, and webhook tokens out of git, docs, logs, and chat output.

Before drafting or validating configuration, read the repo's live sources of truth (do not guess schema or CLI flags):
- [`references/market-defaults-and-constraints.md`](references/market-defaults-and-constraints.md) — recommended per-exchange defaults, lossless vs lightweight `shm_dump_all` presets, and CPU/NIC capacity rules.
- `<repo>/deploy/runtime/README.md` — `runtime_release.py` `assemble` / `verify` / `install` / `rollback` CLI and flags.
- `<repo>/docs/behavior-contracts/runtime-deployment-config.md` — authoritative `runtime.toml` schema (read when filling or debugging specific keys).
- `<repo>/docs/operations/production-release-checklist.md` — pre-flight and post-deploy verification gates.

## Step 1 — Inspect the target host (read-only)

Gather actual host facts over SSH before recommending any CPU, NIC, or cutover mode:
- CPU count, `isolcpus` / `nohz_full` kernel args, and CPUs already occupied by strategy or factor services.
- Network interfaces: management NIC (kernel), DPDK NICs (`ena` PCI address, local IPv4, gateway MAC, RSS queue count, IRQ, public egress IP if relevant).
- Current `market-infra` state: active release (`/opt/market-infra/current`), running systemd units, whether persistent `shm-*` creators exist, and whether a strategy (`mvh-*` etc.) is currently attached to SHM.

**Done when**: host CPU map, NIC inventory, and deployment mode (`fresh install` vs `hot switch preserving SHM creators` vs `cold switch`) are known.

## Step 2 — Interview the user in 2–3 compact rounds

Always present concrete, opinionated **recommended defaults** from [`references/market-defaults-and-constraints.md`](references/market-defaults-and-constraints.md) so the user only overrides exceptions. Group related questions instead of asking one field per turn.

### Round A — Scope, accounts, and symbols
- **Markets & roles**: which products (`bn_spot`, `bn_swap`, `okx_spot`, `okx_swap`, `bitget_swap`, `bybit_linear`, `gate_swap`) and which roles (`market`, `order`, `private`, `probe`).
- **Symbols**: standard 100-pair intersection pool (or custom list).
- **Accounts & modes**: `account_id` per product, `position_mode` (default `one_way`), `okx_spot` `trade_mode`/`auto_borrow` (default `cross`, `auto_borrow = false`), VIP rate-limit overrides (e.g. Bitget `[app.rate_limit.bitget]`), and where credentials live on the target host (never pasted into repo files).

### Round B — Channels, protocols, colo routes, paths, and NICs
- **Per-market channels, protocols, routes, and path counts**: present the lowest-latency recommended table from [`references/market-defaults-and-constraints.md`](references/market-defaults-and-constraints.md) (e.g. OKX full `ws_sbe` `bbo-tbt`/`trades`/`books-l2-tbt` on `colo_aws` AZ4, BN Spot `ws_sbe`+`fix_sbe`, Bitget `ws_sbe` on `lola_a`, Bybit 2×50 split, Gate `ws_sbe`, 4 paths per stream by default). Ask which markets have colo/dedicated lines enabled on this host.
- **NIC assignment**: map management NIC (REST/DNS/syminfo/account_state/order_query) and DPDK NICs (e.g. primary trading + colo NIC, dedicated BN market NIC, secondary order/private egress NIC for BN/Bybit/Gate). Confirm `order_egress_id` and whether each order egress gets a matching `[[app.probe]]`.

### Round C — CPU pinning and `shm_dump_all`
- **CPU layout**: propose a conflict-free table keeping **CPU 0 strictly OS-only**, consolidating control/support/log/probe/writer threads onto `support_cpu` (typically CPU 1), and giving each DPDK ingress an exclusive `rx_cpu` (avoiding strategy/factor cores).
- **`shm_dump_all` configuration**:
  - **Scope** (recommended): dump all enabled `market` (`book_ticker`, `trade`, `depth` + BN `self_built_inputs = true`), `private`, and `order` (`ack`, `probe_ack`, `trigger_to_ack`, `rate_limit`).
  - **Publish / dump container** (recommended default: **Lossless mode**): `publish = "both"` on all enabled `book_ticker`, `trade`, and `level_depth` streams so strategies read Boards while `shm_dump_all` archives lossless Rings. Mention the **Lightweight alternative** (`book_ticker`/`level_depth` = `board`, `trade` = `ring`, `poll_interval_us = 10`) only if SHM memory or cores are tight.
  - **CPU & poll interval**: place `dump.cpu` on a dedicated non-zero isolated CPU with `poll_interval_us = 0` (or `support_cpu` with `poll_interval_us = 10` when cores are scarce); pin `writer_cpu` and `log_cpu` to `support_cpu`; `rotate_minutes = 60`, `retention_hours = 4`.

**Done when**: every field in `runtime.toml` has an explicit user choice or confirmed recommendation, and all hard constraints in [`references/market-defaults-and-constraints.md`](references/market-defaults-and-constraints.md) are satisfied.

## Step 3 — Draft, validate, and confirm before mutation

1. Draft `runtime.toml` (using `<repo>/config/runtime.production.example.toml` as structural reference) with `0600` permissions on the target host / staging area.
2. Run offline validation before touching any live service:
   - `jt_runtime_plan --config <runtime.toml> --check-config`
   - `jt_runtime_plan --config <runtime.toml> --emit-plan-json`
   - `PYTHONDONTWRITEBYTECODE=1 python3 -B deploy/runtime/runtime_release.py assemble ...` and `verify --bundle <bundle>`
3. Present a concise **Cutover Summary** to the user and wait for explicit approval:
   - Target host, git commits (`market_infra` + `gconf`), cutover type (`fresh` / `hot` / `cold` and whether `shm-*` creators stay untouched).
   - Final Market / Order / Private / Probe / `shm_dump_all` / NIC / CPU summary tables.
   - Exact services that will start or restart.

**Done when**: offline `--check-config` + `verify` exit `0` and the user approves execution.

## Step 4 — Execute cutover via existing release tools

- Build target binaries in the repo's AL2023 `aarch64` build environment (`-DINFRA_BUILD_PROFILE=BUILD_RELEASE -DINFRA_NATIVE_ARCH=OFF`) if not already built for the target commit.
- On the target host, always run Python with `PYTHONDONTWRITEBYTECODE=1 python3 -B` to avoid writing `__pycache__` into immutable release directories.
- For full release install/upgrade: run `deploy/runtime/runtime_release.py install --bundle <bundle>` (preserves independent `shm-*` creators automatically).
- For cold cutover (only when SHM ABI or `ServiceHealthBoard` layout changed and user approved): follow Section 2 of `<repo>/docs/operations/production-release-checklist.md` (stop `market-infra.target` + `market-infra` creators only, never touch strategy SHM such as `acct_multi_venue_hedge*` / `shm_multi_venue_hedge*`).
- For scoped single-service hot patch (only when user explicitly requests minimal blast radius): back up existing binary/config, atomically replace via `install` + `mv`, and restart only the affected unit(s).
- If activation fails, rely on `runtime_release.py` rollback or restore the backed-up binary/config and verify recovery.

**Done when**: target systemd services are `active (running)` with `0` failed units.

## Step 5 — Post-deploy verification and topology documentation

Run every applicable check in `<repo>/docs/operations/production-release-checklist.md` (Sections 2–6):
- **Services & health**: `market-infra.target` all active, `NRestarts=0`, `/dev/shm/shm_service_health_board_v1` all slots `Ready` & fresh, 0 `ERROR`/`FATAL` in logs.
- **Market SHM**: `syminfo_v3` `epoch > 0`; every enabled `book_ticker` / `trade` / `depth` advancing (`< 5s`) with expected encoding and `E` timestamp ratio.
- **Order, Private & Probe**: every `(product, account_id, nic)` probe completes `place -> ACK -> NEW -> cancel -> CANCELED` with 0 open orders; rate-limit, balance/position, and `order_query` healthy.
- **`shm_dump_all`**: verify per-market active `.bin` files under `/var/opt/market-infra/data_output/shm_dump/{market,private,order}/` are growing with valid `remote_ipv4_be` and 0 sustained `lapped` warnings.
- **Docs**: offer to update the host topology note (e.g. `my_notes/Work/<IP>/README.md`) with the new release, topology, and changelog (without secrets).

**Done when**: every checked gate passes with concrete evidence reported to the user (or any failed gate is explicitly surfaced with rollback/remediation status).
