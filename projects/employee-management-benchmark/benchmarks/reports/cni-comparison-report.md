# Calico and Cilium WorkSync Benchmark Comparison

Generated: 2026-12-22T16:34:50+00:00

## Scope and selection method

- Application: WorkSync Employee Management.
- Backends: Django and Go.
- Cache modes: Redis cache disabled and enabled.
- Load generator: k6.
- Calico results: original campaign archived under results/calico.
- Cilium results: later campaign archived under results/cilium.
- For each CNI/backend/cache/test combination, the report selects the latest completed run. Cancelled downtime attempts are excluded from the selected comparison but remain in the raw archive.
- A missing status.txt is inferred from the saved k6 threshold results and labelled as inferred.

| CNI | Archived summary attempts | Selected completed cases |
|---|---:|---:|
| calico | 44 | 40 |
| cilium | 85 | 40 |

The comparison should contain 40 matched cases: 2 backends × 2 cache modes × 10 workload profiles. If it contains fewer, inspect the missing raw run directories before drawing conclusions.

## Result counts

| CNI | Backend | Cache mode | PASS | FAIL | Unknown |
|---|---|---|---:|---:|---:|
| calico | django | cache-disabled | 9 | 1 | 0 |
| calico | django | cache-enabled | 8 | 2 | 0 |
| calico | go | cache-disabled | 10 | 0 | 0 |
| calico | go | cache-enabled | 10 | 0 | 0 |
| cilium | django | cache-disabled | 7 | 3 | 0 |
| cilium | django | cache-enabled | 6 | 4 | 0 |
| cilium | go | cache-disabled | 10 | 0 | 0 |
| cilium | go | cache-enabled | 10 | 0 | 0 |

## Matched performance results

Requests/s is the k6 HTTP request rate, not completed user iterations. Mean and p95 latency are milliseconds across the HTTP requests measured by k6. A higher request rate is not a positive result when the run also has a high failure rate.

Percentage changes below are calculated as (Cilium − Calico) / Calico. For latency, a negative percentage means the selected Cilium run had a lower value. These are descriptive differences between separate campaigns, not a causal estimate of CNI overhead.

### Django — cache-disabled

| Test | Calico status | Cilium status | Calico req/s | Cilium req/s | RPS Δ | Calico avg ms | Cilium avg ms | Avg Δ | Calico p95 ms | Cilium p95 ms | p95 Δ | Cilium HTTP fail | Cilium checks |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| smoke | PASS (inferred from k6 thresholds) | PASS | 5.59 | 5.47 | -2.2% | 14.73 | 19.03 | 29.2% | 15.89 | 38.49 | 142.3% | 0.00% | 100.00% |
| baseline | PASS (inferred from k6 thresholds) | PASS | 27.68 | 27.68 | 0.0% | 13.58 | 13.52 | -0.4% | 12.25 | 12.61 | 2.9% | 0.00% | 100.00% |
| load-20 | PASS (inferred from k6 thresholds) | PASS | 88.74 | 88.32 | -0.5% | 57.79 | 58.86 | 1.8% | 94.47 | 109.81 | 16.2% | 0.00% | 100.00% |
| load-50 | PASS (inferred from k6 thresholds) | PASS | 79.22 | 79.41 | 0.2% | 460.66 | 459.34 | -0.3% | 447.46 | 483.73 | 8.1% | 0.00% | 100.00% |
| stress | PASS (inferred from k6 thresholds) | FAIL (k6 exit code: 99) | 54.65 | 154.95 | 183.5% | 851.25 | 269.73 | -68.3% | 1932.73 | 1391.28 | -28.0% | 64.35% | 46.27% |
| spike | PASS (inferred from k6 thresholds) | FAIL (k6 exit code: 99) | 70.08 | 339.56 | 384.5% | 468.49 | 92.73 | -80.2% | 764.25 | 351.92 | -54.0% | 78.15% | 22.95% |
| soak | PASS (inferred from k6 thresholds) | PASS | 99.97 | 94.03 | -5.9% | 33.16 | 45.77 | 38.0% | 86.19 | 114.10 | 32.4% | 0.00% | 100.00% |
| breakpoint | FAIL (inferred from k6 thresholds) | FAIL (k6 exit code: 99) | 59.59 | 181.15 | 204.0% | 941.57 | 268.98 | -71.4% | 2349.83 | 1808.60 | -23.0% | 77.28% | 28.88% |
| availability | PASS | PASS | 5.78 | 5.77 | -0.2% | 6.07 | 6.36 | 4.8% | 9.95 | 11.19 | 12.4% | 0.00% | 100.00% |
| downtime-recovery | PASS | PASS | 1.00 | 1.00 | 0.0% | 0.45 | 0.43 | -5.0% | 0.67 | 0.57 | -15.1% | 0.00% | 100.00% |

### Django — cache-enabled

| Test | Calico status | Cilium status | Calico req/s | Cilium req/s | RPS Δ | Calico avg ms | Cilium avg ms | Avg Δ | Calico p95 ms | Cilium p95 ms | p95 Δ | Cilium HTTP fail | Cilium checks |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| smoke | PASS | PASS | 5.43 | 5.24 | -3.5% | 20.13 | 26.90 | 33.6% | 57.20 | 104.51 | 82.7% | 0.00% | 100.00% |
| baseline | PASS | PASS | 27.79 | 27.73 | -0.2% | 12.01 | 13.45 | 12.0% | 10.59 | 13.09 | 23.6% | 0.00% | 100.00% |
| load-20 | PASS | PASS | 100.94 | 101.19 | 0.3% | 30.79 | 30.16 | -2.0% | 72.56 | 70.46 | -2.9% | 0.00% | 100.00% |
| load-50 | PASS | FAIL (k6 exit code: 99) | 90.28 | 107.79 | 19.4% | 383.98 | 294.40 | -23.3% | 382.73 | 304.82 | -20.4% | 18.26% | 81.71% |
| stress | FAIL (k6 exit code: 99) | FAIL (k6 exit code: 99) | 55.74 | 162.38 | 191.3% | 888.21 | 243.47 | -72.6% | 1630.23 | 1194.07 | -26.8% | 61.00% | 49.26% |
| spike | PASS | FAIL (k6 exit code: 99) | 82.39 | 354.07 | 329.8% | 394.85 | 88.84 | -77.5% | 454.61 | 314.27 | -30.9% | 75.40% | 25.68% |
| soak | PASS | PASS | 110.64 | 112.44 | 1.6% | 13.86 | 10.98 | -20.8% | 49.87 | 49.67 | -0.4% | 0.00% | 100.00% |
| breakpoint | FAIL (k6 exit code: 99) | FAIL (k6 exit code: 99) | 68.93 | 249.49 | 261.9% | 828.13 | 187.18 | -77.4% | 1656.30 | 1091.77 | -34.1% | 73.16% | 35.44% |
| availability | PASS | PASS | 5.81 | 5.81 | 0.1% | 5.39 | 5.30 | -1.8% | 9.13 | 8.74 | -4.2% | 0.00% | 100.00% |
| downtime-recovery | PASS | PASS | 1.00 | 1.00 | 0.0% | 0.46 | 0.42 | -9.5% | 0.80 | 0.52 | -34.5% | 0.00% | 100.00% |

### Go — cache-disabled

| Test | Calico status | Cilium status | Calico req/s | Cilium req/s | RPS Δ | Calico avg ms | Cilium avg ms | Avg Δ | Calico p95 ms | Cilium p95 ms | p95 Δ | Cilium HTTP fail | Cilium checks |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| smoke | PASS (inferred from k6 thresholds) | PASS | 5.80 | 5.78 | -0.4% | 8.23 | 8.91 | 8.3% | 3.40 | 3.91 | 15.0% | 0.00% | 100.00% |
| baseline | PASS (inferred from k6 thresholds) | PASS | 28.22 | 28.42 | 0.7% | 8.98 | 8.34 | -7.1% | 5.92 | 4.32 | -27.0% | 0.00% | 100.00% |
| load-20 | PASS (inferred from k6 thresholds) | PASS | 108.43 | 109.27 | 0.8% | 17.21 | 15.97 | -7.2% | 5.74 | 4.47 | -22.2% | 0.00% | 100.00% |
| load-50 | PASS (inferred from k6 thresholds) | PASS | 233.74 | 236.92 | 1.4% | 46.56 | 43.52 | -6.5% | 16.58 | 6.14 | -63.0% | 0.00% | 100.00% |
| stress | PASS (inferred from k6 thresholds) | PASS | 204.52 | 227.05 | 11.0% | 98.89 | 72.53 | -26.7% | 309.04 | 236.63 | -23.4% | 0.00% | 100.00% |
| spike | PASS (inferred from k6 thresholds) | PASS | 397.38 | 495.42 | 24.7% | 80.59 | 64.39 | -20.1% | 151.58 | 122.11 | -19.4% | 0.00% | 100.00% |
| soak | PASS (inferred from k6 thresholds) | PASS | 117.37 | 117.80 | 0.4% | 3.52 | 2.93 | -16.9% | 5.18 | 3.96 | -23.5% | 0.00% | 100.00% |
| breakpoint | PASS (inferred from k6 thresholds) | PASS | 234.31 | 254.31 | 8.5% | 107.89 | 85.73 | -20.5% | 340.50 | 278.62 | -18.2% | 0.00% | 100.00% |
| availability | PASS | PASS | 5.93 | 5.94 | 0.2% | 1.87 | 1.61 | -14.1% | 3.29 | 2.92 | -11.3% | 0.00% | 100.00% |
| downtime-recovery | PASS | PASS | 1.00 | 1.00 | -0.0% | 0.43 | 0.42 | -1.2% | 0.52 | 0.53 | 0.7% | 0.00% | 100.00% |

### Go — cache-enabled

| Test | Calico status | Cilium status | Calico req/s | Cilium req/s | RPS Δ | Calico avg ms | Cilium avg ms | Avg Δ | Calico p95 ms | Cilium p95 ms | p95 Δ | Cilium HTTP fail | Cilium checks |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| smoke | PASS | PASS | 5.76 | 5.75 | -0.1% | 9.45 | 9.62 | 1.7% | 3.21 | 4.46 | 39.0% | 0.00% | 100.00% |
| baseline | PASS | PASS | 28.21 | 28.40 | 0.7% | 9.42 | 8.37 | -11.2% | 6.04 | 4.34 | -28.2% | 0.00% | 100.00% |
| load-20 | PASS | PASS | 108.45 | 109.31 | 0.8% | 17.05 | 16.03 | -6.0% | 6.52 | 4.82 | -26.1% | 0.00% | 100.00% |
| load-50 | PASS | PASS | 235.44 | 237.31 | 0.8% | 44.89 | 43.09 | -4.0% | 11.03 | 7.66 | -30.5% | 0.00% | 100.00% |
| stress | PASS | PASS | 219.41 | 230.91 | 5.2% | 80.84 | 69.13 | -14.5% | 275.22 | 239.24 | -13.1% | 0.00% | 100.00% |
| spike | PASS | PASS | 442.55 | 522.91 | 18.2% | 72.15 | 61.11 | -15.3% | 142.16 | 119.51 | -15.9% | 0.00% | 100.00% |
| soak | PASS | PASS | 117.48 | 117.78 | 0.3% | 3.38 | 2.95 | -12.8% | 4.92 | 4.14 | -15.9% | 0.00% | 100.00% |
| breakpoint | PASS | PASS | 242.66 | 268.51 | 10.7% | 97.74 | 72.60 | -25.7% | 330.91 | 253.05 | -23.5% | 0.00% | 100.00% |
| availability | PASS | PASS | 5.93 | 5.94 | 0.2% | 1.83 | 1.53 | -16.5% | 3.09 | 2.70 | -12.6% | 0.00% | 100.00% |
| downtime-recovery | PASS | PASS | 1.00 | 1.00 | -0.0% | 0.41 | 0.43 | 5.8% | 0.52 | 0.56 | 7.8% | 0.00% | 100.00% |

## Interpretation

### Go backend

The selected Go runs pass all ten profiles in both cache modes under both CNIs. The Cilium campaign shows higher request rates in several profiles and lower mean latency in many of the matched comparisons. This is an observation about these two campaigns, not proof that Cilium alone caused the differences.

### Django backend

The selected Cilium Django runs fail more high-concurrency profiles than the selected Calico runs. In the cache-disabled Cilium campaign, stress, spike, and breakpoint fail their k6 thresholds. In the cache-enabled Cilium campaign, load-50, stress, spike, and breakpoint fail. The corresponding Cilium runs show high HTTP failure rates and reduced check pass rates. These failures must not be hidden by their higher request-rate figures: failed requests still contribute to HTTP request rate.

At moderate load, Django's cache-disabled load-20 and load-50 request rates and average latency are very close between the campaigns. That is a useful matched observation, but the broader high-load behavior is inconsistent.

### Cache mode

Cache-enabled and cache-disabled runs are separate test conditions. The report compares like cache modes across CNI campaigns; it does not claim that enabling Redis caused the observed differences. Cache state, Redis readiness, data contents, and the application configuration can all affect results.

## Comparability limits

1. **Different campaign dates.** Calico runs are from 15–16 December 2026; Cilium runs are from 19–21 December 2026. They were not an interleaved A/B test.
2. **Different application revisions.** Calico metadata records Git commit b944603dada07447f658948fe181301c05a8818d; selected Cilium metadata records 07821c6794557eb04202841f0c2eedb154faa94a. The backend and benchmark code therefore changed between campaigns.
3. **Different Helm revisions.** Calico cache-disabled and cache-enabled runs use recorded Helm revisions 4 and 5 respectively; the selected Cilium runs use revision 5. A revision number is meaningful only within its release history.
4. **Resource budgets differ between the application backends.** The checked-in chart gives Django and Go different memory requests and limits. This affects backend-vs-backend interpretation.
5. **Separate databases.** Django and Go use employee_django and employee_go. The runner does not verify equal row counts, indexes, or data distributions.
6. **Application Pod placement is not the whole topology.** Run metadata generally places the APIs on k8s-worker-01, but metadata node fields are unreliable in some archived records. Each run's pods.txt is the better evidence. Database and Redis placement/roles should also be inspected per run; the report does not assume they were identical.
7. **No comparable CPU/memory series.** The archived k6 summaries measure HTTP behavior. The Calico campaign predates the Metrics Server installation, and the archive does not contain comparable node/pod CPU and memory time series for both campaigns.
8. **Cilium observability setting.** Hubble was temporarily disabled during the Cilium benchmark campaign to reduce observability overhead, then enabled again. Keep this in mind when interpreting the captured environment.
9. **Read-oriented workload.** The k6 profiles repeatedly call administrator dashboard and list endpoints. They do not represent a balanced mix of employee clock-in, clock-out, leave submission, and administrator write operations.
10. **Not a network-only benchmark.** k6 measures the complete browser/API/application/database request path. It does not isolate packet forwarding cost, eBPF datapath latency, or CNI throughput.
11. **Rerun selection.** The Cilium archive includes multiple attempts for many profiles. This report selects the latest completed attempt, not the fastest or best attempt. All attempts remain available under results/cilium.
12. **Calico status inference.** Some Calico cache-disabled runs lack status.txt. The report infers their result from exported k6 threshold outcomes and labels those statuses as inferred.

## What this report supports

- It supports a descriptive comparison of the archived WorkSync request behavior under the two CNI campaigns.
- It shows that the Go backend passed the selected profiles in both campaigns.
- It shows that selected Cilium Django high-concurrency runs had substantially higher failure rates in several profiles.
- It does not establish that Cilium is universally faster or slower than Calico.
- It does not isolate CNI overhead from application revision, data, resource, cache, and timing differences.

## How to regenerate

Run from this directory:

~~~bash
python3 generate_cni_comparison_report.py
~~~

The generator reads the raw run metadata, k6 summaries, and status files. It writes:

- reports/cni-comparison-report.md
- reports/cni-comparison-results.csv

Raw run records remain the source of truth. Do not delete individual result folders after generating the report.

## Raw results and related documentation

- Calico raw results: <code>results/calico/</code>
- Cilium raw results: <code>results/cilium/</code>
- Existing Calico-only report: <code>reports/calico-benchmark-report.md</code>
- Benchmark runner and k6 profiles: <code>benchmark.sh</code> and <code>k6/</code>
- [WorkSync application and benchmarking guide](../../../../docs/work-sync-application-and-benchmarking.md)
- [Cilium networking and Hubble guide](../../../../docs/cilium-networking-and-hubble.md)

