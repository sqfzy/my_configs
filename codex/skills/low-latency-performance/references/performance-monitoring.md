# Performance Monitoring Reference for Low-Latency Trading Systems

General Linux/Rust engineering reference for latency and resource telemetry. Hot-path design principles live in [performance principles](performance-principles.md).

## Goals and Monitoring Tiers

Collect resource and latency telemetry to explain jitter and validate optimizations without perturbing the Hot Path. Organize metrics by collection cost:

| Tier | Goal | Mechanism | Key Signals |
| :--- | :--- | :--- | :--- |
| **Continuous** | Always-on health with minimal overhead | Thread-local counters, lock-free rings, cold `/proc` & `AllocMonitor` snapshots | Stage latency distributions (`p50`/`p95`/`p99`/`p99.9`/`p99.99`/`Max`), throughput, drops/backpressure, allocation counts/bytes, RSS, minor/major page faults, context switches, CPU migrations, Worker Pulse utilization, clock drift |
| **Event-Based** | Explain anomalies continuous metrics cannot isolate | `perf stat`, tracepoints, eBPF (`bpftrace`), `ethtool`, `turbostat` | L1/L2/LLC/dTLB/iTLB misses, branch misses, HITM/cache transfers, scheduler latency, IRQs/SoftIRQs, syscalls, direct reclaim, THP split/compaction, NUMA remote access, C-states/frequency scaling |
| **Profiling** | Pinpoint call-path and microarchitectural bottlenecks | `perf record` / Top-Down / flame graphs / off-CPU profiling (in isolated test runs) | Frontend/backend stalls, instruction retirement (IPC/CPI), kernel functions, allocator call sites, false sharing |

Distinguish three memory concepts when reading metrics: **memory allocation** (allocator request), **page allocation** (kernel physical pages), and **page fault** (first virtual-to-physical mapping on access). Completing an allocation does not guarantee resident writable pages.

Do not sum independently computed stage percentiles to estimate an end-to-end percentile. Across hosts, separate network transit from clock synchronization error.

## Key Metric Dimensions

| Dimension | Metrics to Inspect | Primary Failure Mode |
| :--- | :--- | :--- |
| **Memory & VM** | Alloc/dealloc count & bytes, live bytes, RSS, minor/major faults, direct reclaim, THP split/collapse, swap | Hot-path heap churn, unmapped pages, memory pressure, unbounded retention |
| **CPU Cache & Pipeline** | Cycles, instructions, IPC/CPI, L1D/L1I/L2/LLC misses, dTLB/iTLB misses, branch misses, HITM | Poor data locality, instruction-cache bloat, false sharing across cores |
| **Scheduling & Kernel** | Voluntary/involuntary switches, CPU migrations, wakeup latency, run-queue length, syscalls, hard/soft IRQs, CPU steal, cgroup throttling | Preemption, broken affinity, timer/NIC interrupts, host VM contention |
| **NUMA & Power** | Local vs remote node accesses, NUMA page migrations, CPU frequency, C-state/P-state, thermal throttling | Cross-socket allocation/pinning mismatch, deep sleep wakeup spikes |
| **Concurrency & Queues** | Lock wait/hold, CAS retries, spin ratio, queue depth, queue wait time, drops, backpressure, deadline misses | Shared-counter contention, producer-consumer imbalance |
| **Storage & Network** | Disk I/O latency, dirty pages/writeback, `fsync` stalls; RX/TX drops, NIC ring usage, TCP retransmits, softIRQ time | Synchronous logging stalls, NIC queue overflow or IRQ interference |
| **Clocks** | Clocksource, monotonic tick cost, TSC skew, clock drift, NTP/PTP offset | Unstable Clock readings or cross-core timestamp skew |

## Monitoring Overhead Evaluation

Measure each monitoring feature independently before enabling it in production:

1. Baseline (monitoring disabled)
2. Basic Worker Pulse counters
3. Latency sample emission and histogram aggregation
4. Process/allocator cold snapshots (`ProcessMetricsCollector`, `AllocMonitor`)
5. External PMU / eBPF tracing

Compare CPU utilization, memory footprint, hot-path cycles, `p50`/`p99`/`p99.9`/`Max` latency, and throughput under identical hardware, kernel, CPU affinity, NUMA topology, and workload. See [benchmarks/README.md](../../benchmarks/README.md#monitoring-overhead-evaluation) for `ephemeral`'s reproducible overhead harness.

## Diagnosing Latency Anomalies (Mapped to `ephemeral` Tools)

| Symptom | First Areas to Investigate | `ephemeral` Tool / Entry Point |
| :--- | :--- | :--- |
| Sudden `p99` / `p99.9` spike | Scheduler preemptions, IRQs, softIRQs, page faults | [`tools/hot-core-watch.sh`](../../tools/README.md) · [`tools/jitter-trace.sh`](../../tools/README.md) · `perf sched timehist` |
| Normal CPU usage but rising latency | Cache/TLB misses, branch misses, scheduling waits | [`benchmarks/scripts/perf-stat.sh`](../../benchmarks/README.md#linux-diagnostic-scripts) (`PERF_GROUP=core\|cache\|tlb`) |
| Steady-state syscalls or page faults | Accidental blocking I/O, clock/allocator syscalls, missing pre-touch/`mlockall` | [Steady-state syscall check](../../tools/README.md#steady-state-syscall-check) · [`tools/host-preflight.sh`](../../tools/README.md) |
| Growing RSS / unexpected heap growth | Live allocations, unretired metadata, container growth | `common::AllocMonitor` · `ExecutionView::capacity_snapshot()` · [allocation tests](../../docs/guides/testing-and-verification.md) |
| High CPU without throughput growth | Contended atomics, false sharing, unproductive spinning | `perf c2c` / `flamegraph.sh` · `Worker Pulse` busy/idle ratio in [telemetry](../../crates/telemetry/README.md) |
| Queue drops or backpressure bursts | Producer/consumer imbalance, slow cold writer/compactor | `QueueMetrics`, `LogWriter`/`LogCompactor` stats, [ephemeral-top](../../tools/ephemeral-top/README.md), [Grafana stack](../../tools/monitoring/README.md) |
| Frequency swings or VM steal | Deep C-states, P-state scaling, hypervisor scheduling | `turbostat` · [`tools/host-tune.sh`](../../tools/README.md) · `ProcessMetricsCollector` |

### Standard Analysis Workflow

1. Confirm the anomaly is real and check sample counts and percentile definitions.
2. Isolate the affected worker and execution stage (e.g., `trading-host` `latency-breakdown`).
3. Correlate the anomaly window against host scheduling, IRQ, fault, and queue metrics.
4. Capture targeted PMU or tracepoint data without multiplexing distortion.
5. Apply one focused change and re-run paired before/after benchmarks under identical conditions, recording CPU model, kernel, affinity, NUMA topology, and workload.
