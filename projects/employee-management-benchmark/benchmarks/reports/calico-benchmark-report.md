# Calico Kubernetes Benchmark Report

Generated: 2026-12-16T23:44:56+03:30

## Scope

- Application: WorkSync Employee Management
- Backends: Django and Go
- Kubernetes networking: Calico
- Cache modes: Redis cache disabled and enabled
- Load generator: k6
- Results source: original k6 summary JSON, metadata, status and recovery JSON files

## Result summary

| Cache mode | Backend | PASS | FAIL | Other / unknown |
|---|---|---:|---:|---:|
| cache-disabled | django | 9 | 1 | 0 |
| cache-disabled | go | 10 | 0 | 0 |
| cache-enabled | django | 8 | 2 | 0 |
| cache-enabled | go | 10 | 0 | 0 |

## Performance comparison

Latency is reported in milliseconds. HTTP failure and check rates are percentages.
Throughput is the k6 HTTP request rate, not application CPU capacity.

### cache-disabled

| Test | Backend | Status | Requests/s | Avg ms | p95 ms | HTTP failures | Checks passed |
|---|---|---|---:|---:|---:|---:|---:|
| smoke | django | PASS (inferred from k6 thresholds) | 5.59 | 14.73 | 15.89 | 0.00% | 100.00% |
| smoke | go | PASS (inferred from k6 thresholds) | 5.80 | 8.23 | 3.40 | 0.00% | 100.00% |
| baseline | django | PASS (inferred from k6 thresholds) | 27.68 | 13.58 | 12.25 | 0.00% | 100.00% |
| baseline | go | PASS (inferred from k6 thresholds) | 28.22 | 8.98 | 5.92 | 0.00% | 100.00% |
| load-20 | django | PASS (inferred from k6 thresholds) | 88.74 | 57.79 | 94.47 | 0.00% | 100.00% |
| load-20 | go | PASS (inferred from k6 thresholds) | 108.43 | 17.21 | 5.74 | 0.00% | 100.00% |
| load-50 | django | PASS (inferred from k6 thresholds) | 79.22 | 460.66 | 447.46 | 0.00% | 100.00% |
| load-50 | go | PASS (inferred from k6 thresholds) | 233.74 | 46.56 | 16.58 | 0.00% | 100.00% |
| stress | django | PASS (inferred from k6 thresholds) | 54.65 | 851.25 | 1932.73 | 0.15% | 99.85% |
| stress | go | PASS (inferred from k6 thresholds) | 204.52 | 98.89 | 309.04 | 0.00% | 100.00% |
| spike | django | PASS (inferred from k6 thresholds) | 70.08 | 468.49 | 764.25 | 0.23% | 99.80% |
| spike | go | PASS (inferred from k6 thresholds) | 397.38 | 80.59 | 151.58 | 0.00% | 100.00% |
| soak | django | PASS (inferred from k6 thresholds) | 99.97 | 33.16 | 86.19 | 0.00% | 100.00% |
| soak | go | PASS (inferred from k6 thresholds) | 117.37 | 3.52 | 5.18 | 0.00% | 100.00% |
| breakpoint | django | FAIL (inferred from k6 thresholds) | 59.59 | 941.57 | 2349.83 | 7.16% | 94.64% |
| breakpoint | go | PASS (inferred from k6 thresholds) | 234.31 | 107.89 | 340.50 | 0.00% | 100.00% |
| availability | django | PASS | 5.78 | 6.07 | 9.95 | 0.00% | 100.00% |
| availability | go | PASS | 5.93 | 1.87 | 3.29 | 0.00% | 100.00% |
| downtime-recovery | django | PASS | 1.00 | 0.45 | 0.67 | 0.00% | 100.00% |
| downtime-recovery | go | PASS | 1.00 | 0.43 | 0.52 | 0.00% | 100.00% |

### cache-enabled

| Test | Backend | Status | Requests/s | Avg ms | p95 ms | HTTP failures | Checks passed |
|---|---|---|---:|---:|---:|---:|---:|
| smoke | django | PASS | 5.43 | 20.13 | 57.20 | 0.00% | 100.00% |
| smoke | go | PASS | 5.76 | 9.45 | 3.21 | 0.00% | 100.00% |
| baseline | django | PASS | 27.79 | 12.01 | 10.59 | 0.00% | 100.00% |
| baseline | go | PASS | 28.21 | 9.42 | 6.04 | 0.00% | 100.00% |
| load-20 | django | PASS | 100.94 | 30.79 | 72.56 | 0.00% | 100.00% |
| load-20 | go | PASS | 108.45 | 17.05 | 6.52 | 0.00% | 100.00% |
| load-50 | django | PASS | 90.28 | 383.98 | 382.73 | 0.05% | 99.95% |
| load-50 | go | PASS | 235.44 | 44.89 | 11.03 | 0.00% | 100.00% |
| stress | django | FAIL (k6 exit code: 99) | 55.74 | 888.21 | 1630.23 | 4.24% | 95.76% |
| stress | go | PASS | 219.41 | 80.84 | 275.22 | 0.00% | 100.00% |
| spike | django | PASS | 82.39 | 394.85 | 454.61 | 0.18% | 99.82% |
| spike | go | PASS | 442.55 | 72.15 | 142.16 | 0.00% | 100.00% |
| soak | django | PASS | 110.64 | 13.86 | 49.87 | 0.00% | 100.00% |
| soak | go | PASS | 117.48 | 3.38 | 4.92 | 0.00% | 100.00% |
| breakpoint | django | FAIL (k6 exit code: 99) | 68.93 | 828.13 | 1656.30 | 6.13% | 95.29% |
| breakpoint | go | PASS | 242.66 | 97.74 | 330.91 | 0.00% | 100.00% |
| availability | django | PASS | 5.81 | 5.39 | 9.13 | 0.00% | 100.00% |
| availability | go | PASS | 5.93 | 1.83 | 3.09 | 0.00% | 100.00% |
| downtime-recovery | django | PASS | 1.00 | 0.46 | 0.80 | 0.00% | 100.00% |
| downtime-recovery | go | PASS | 1.00 | 0.41 | 0.52 | 0.00% | 100.00% |

## Downtime and recovery

| Cache mode | Backend | Recovery seconds | Rollout completed | Health recovered |
|---|---|---:|---|---|
| cache-disabled | django | 13 | True | True |
| cache-disabled | go | 12 | True | True |
| cache-enabled | django | 12 | True | True |
| cache-enabled | go | 11 | True | True |

## Important observations

- Cache-enabled Django Stress and Breakpoint failed their configured k6 thresholds (exit code 99). These failures are preserved as benchmark outcomes.
- Cache-enabled Go passed all ten benchmark scenarios.
- Both cache-enabled downtime tests completed successfully after the cancelled attempts; cancelled attempts remain in the CSV history.
- Cache-disabled historical status files are incomplete. Where status.txt is missing, PASS/FAIL is inferred from the threshold results embedded in the k6 summary and explicitly labelled as inferred.
- These are observed results from separate runs, not a controlled proof that Redis caching caused a performance change.
- Kubernetes Metrics Server was not available during these benchmarks; CPU and memory comparisons are therefore not included.

## Test configuration

| Test | Configuration |
|---|---|
| Smoke | 1 VU, 10 seconds |
| Baseline | 5 VUs, 60 seconds |
| Load 20 | 20 VUs, 120 seconds |
| Load 50 | 50 VUs, 120 seconds |
| Stress | Ramp to 125 VUs, 195 seconds |
| Spike | 5 to 100 VUs, 165 seconds |
| Soak | 20 VUs, 30 minutes |
| Breakpoint | Ramp to 150 VUs, 255 seconds |
| Availability | 1 VU, 30 minutes |
| Downtime & Recovery | 1 VU, 8 minutes, controlled API restart |

## Data files

- Raw k6 summaries, run logs, metadata and recovery records are retained under `results/calico/`.
- Machine-readable consolidated measurements: `calico-benchmark-results.csv`.
- This report is generated by `generate_calico_report.py`.

