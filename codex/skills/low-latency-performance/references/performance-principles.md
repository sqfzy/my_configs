# High-Performance and Low-Latency System Design Principles

General engineering reference for high-performance and low-latency system design.

## 1. Algorithms and Work Reduction

Reduce the amount of work first. Lowering algorithmic complexity and eliminating redundant work usually yields greater benefits than optimizing individual instructions.

1. **Choose Appropriate Algorithms and Data Structures**: Select efficient algorithms and data structures for the actual operation patterns, prioritizing lower time complexity.
2. **Indexing**: Replace repeated traversal and searching with indexed lookups, using structures such as hash maps, hash sets, or directly indexed arrays.
3. **Incremental Computation**: Process only new or changed data instead of traversing the entire dataset each time.
4. **Incremental Aggregation**: Maintain totals, counts, and statistical state to avoid repeatedly recomputing aggregates such as sums and means.
5. **Precomputation**: Move calculations that can be performed in advance out of the hot path, and use their results directly at runtime.
6. **Memoization and Caching**: Cache reusable results to avoid repeating the same computation.
7. **Reduce Traversals**: Combine multiple scans into one pass that performs filtering, classification, and aggregation together.
8. **Optimize Loop Structure**: Use techniques such as two-pointer algorithms, sliding windows, and scans over sorted data to avoid unnecessary nested loops.
9. **Selective Processing**: Process only valid, relevant, or changed data instead of the entire dataset.
10. **Early Filtering and Termination**: Filter out invalid data early and stop unnecessary computation as soon as the required conditions are met.
11. **Lazy and On-Demand Evaluation**: Perform a computation only when its result is actually needed.
12. **Batch Processing**: Combine operations where appropriate to amortize fixed overhead.

## 2. Memory and Data Layout

Minimize memory allocation, data movement, and random access to improve CPU cache utilization.

13. **Preallocation**: Allocate the required memory in advance to avoid dynamic allocation, deallocation, and resizing during steady-state operation.
14. **Cache Locality**: Place data that is frequently accessed together in adjacent memory locations to improve CPU cache hit rates.
15. **Reduce Pointer Indirection**: Prefer contiguous memory layouts to reduce pointer chasing and random memory access.
16. **Compact Data Structures**: Control data structure sizes by minimizing unnecessary fields, padding, and wasted cache space.
17. **Avoid False Sharing**: Prevent different CPU cores from frequently modifying independent variables that share a cache line.
18. **Data-Oriented Design**: Organize data layouts around actual access patterns rather than solely around relationships between business objects.
19. **Reduce Data Copies**: Reuse existing data where possible to avoid unnecessary memory copies and data conversions.
20. **Use Zero-Copy Appropriately**: Reduce copies between buffers where appropriate to lower memory bandwidth consumption.

## 3. Virtual Memory and Page Management

Reduce runtime overhead from virtual memory management, avoiding page faults, swapping, and translation lookaside buffer (TLB) misses.

21. **Avoid Page Faults**: Keep hot paths from accessing pages whose physical mappings have not yet been established, reducing kernel overhead and latency jitter from page fault handling.
22. **Memory Pre-touch**: Read and write the required memory regions during initialization so that pages are allocated and mapped in advance, avoiding page faults on first access at runtime.
23. **Lock Critical Memory**: Use `mlock` / `mlockall` for critical memory regions to prevent pages from being swapped out and keep the critical working set resident in physical memory.
24. **Use Huge Pages Appropriately**: For large, stable memory working sets, consider 2 MB or 1 GB huge pages to expand TLB coverage and reduce address translation cache misses.
25. **Optimize TLB Locality**: Reduce the number of pages occupied by hot data and improve page access locality to lower TLB misses.
26. **Manage the Working Set**: Control the size of hot data and reserve enough physical memory to avoid page reclaim and swapping under memory pressure.
27. **NUMA Page Placement**: Coordinate CPU affinity with memory first-touch policies so that pages are allocated on the NUMA node that actually uses them whenever possible.

## 4. Instruction and Computation Optimization

Reduce instruction execution overhead and make effective use of the CPU's execution capabilities.

28. **Function Inlining**: Inline suitable small hot functions to reduce call overhead and expose further compiler optimization opportunities.
29. **Reduce Branches**: Eliminate unnecessary conditional checks to reduce the likelihood of branch mispredictions.
30. **Improve Branch Predictability**: Keep execution paths stable so the CPU can predict subsequent execution more reliably.
31. **Avoid Redundant Computation**: Reuse existing results instead of repeating the same logic.
32. **Use SIMD and Vectorization**: Use vector instructions where appropriate to process multiple data elements in a single instruction.
33. **Reduce Dynamic Dispatch**: Prefer static dispatch where appropriate to reduce indirect calls and enable more compiler optimization.

## 5. Concurrency and Synchronization

Reduce coordination costs between threads and keep computation and data local where possible.

34. **Reduce Lock Contention**: Keep contended mutexes and read-write locks off hot paths where possible.
35. **Reduce Atomic Operations**: Avoid unnecessary atomic loads and stores, especially when multiple cores contend for the same cache line.
36. **Reduce Communication Between Threads**: Complete processing locally where possible to reduce data transfers between threads.
37. **CPU Affinity**: Pin critical threads to selected CPU cores to reduce migration and cache cold starts.
38. **NUMA Awareness**: Prefer memory local to the NUMA node on which a thread runs.
39. **Reduce Context Switches**: Minimize unnecessary thread blocking, wakeups, and scheduling migrations.

## 6. Execution Paths and Runtime Overhead

Reduce uncontrolled operations on hot paths to make execution more stable and predictable.

40. **Reduce System Calls**: Avoid frequent transitions into kernel mode on hot paths.
41. **Use Bounded Queues**: Bound resource usage to prevent unbounded growth and unpredictable memory pressure.
42. **Improve Runtime Predictability**: Avoid blocking I/O, dynamic resizing, uncontrolled allocation, and background cleanup on hot paths.
43. **Isolate Resource Contention**: Prevent compilation, logging, monitoring, and background tasks from interfering with critical threads.
44. **Batch Appropriately**: Combine operations to amortize fixed overhead while accounting for the additional waiting time that batching can introduce.

## 7. Performance Engineering and Validation

Performance optimization must be grounded in actual measurement rather than theory or isolated benchmarks alone.

45. **Optimize Hot Paths First**: Use profiling to identify actual bottlenecks instead of applying equal optimization effort to all code.
46. **Focus on Tail Latency**: Track p95, p99, and p99.9 as well as average latency.
47. **Keep Execution Time Predictable**: Reduce occasional long-running operations and prioritize stable latency.
48. **Measure Before Optimizing**: Validate optimizations with benchmarks, profilers, and hardware performance counters.
49. **Optimize the Complete Data Flow**: Analyze the full path from input through computation to output, accounting for pipeline overhead as well as individual function costs.
50. **Evaluate Trade-offs**: Consider CPU usage, memory, caches, complexity, and maintainability together, avoiding excessive design complexity for a local performance gain.

---

## 8. Core Guiding Principles

The principles above can be summarized as five optimization goals.

| Goal | Guiding Idea |
| :--- | :--- |
| Reduce work | Lower algorithmic complexity and eliminate redundant computation and unnecessary processing. |
| Reduce data movement | Improve cache locality and reduce copies and transfers between cores. |
| Reduce execution overhead | Reduce instructions, branches, function calls, and system calls. |
| Reduce synchronization and waiting | Use fewer locks and reduce contention, blocking, and context switches. |
| Reduce uncertainty | Preallocate memory, warm up pages, bound resources, and use predictable execution paths. |

## 9. Optimization Guidelines

- **Complexity does not determine actual performance**: Hash map lookups have average O(1) complexity, but a linear scan over a small contiguous array may be faster.
- **More inlining is not always better**: Excessive inlining can cause code growth and increase instruction cache pressure.
- **Cache locality does not justify indiscriminate padding**: Cache line space is valuable; design layouts around actual access patterns.
- **Zero-copy is not always faster**: It can introduce more complex lifetime management, synchronization, and memory access costs.
- **Fewer branches are not always faster**: A branchless implementation may need to execute more instructions.
- **Incremental computation requires consistency**: Correctly handle updates, deletions, out-of-order data, and state recovery.
- **Batching does not always suit low latency**: Higher throughput may come at the cost of additional waiting time for individual requests.
- **Preallocation does not mean pages are ready**: Combine it with pre-touching and memory locking as needed to avoid runtime page faults.
- **Huge pages are not always faster**: They increase memory management granularity; evaluate them against working set size, TLB pressure, and system configuration.
- **Limit the scope of memory locking**: Locking too much memory can affect memory management for other processes.
- **NUMA locality depends on the actual topology**: Design thread affinity and page first-touch policies together.
- **Avoid premature optimization**: Measure and locate the bottleneck before choosing an optimization technique.

## 10. Final Principle

Performance optimization follows these priorities:

1. **Reduce work first**: Eliminate unnecessary computation, traversal, searching, and data processing.
2. **Then optimize data access**: Reduce allocations, copies, random access, and cache misses.
3. **Then optimize memory management**: Prepare pages in advance and reduce page faults, TLB misses, and swapping.
4. **Then improve execution efficiency**: Reduce instructions, branches, function calls, and system calls.
5. **Then optimize concurrency structure**: Reduce lock contention, communication between cores, and resource contention.
6. **Finally, validate the overall effect**: Verify the benefits with realistic workloads, benchmarks, and profiling.

**Overall objective: Preserve correctness and maintainability while performing the necessary computation with as little work, data movement, synchronization overhead, and runtime uncertainty as possible, achieving higher throughput and lower, more stable latency.**
