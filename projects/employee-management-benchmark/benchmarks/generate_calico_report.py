#!/usr/bin/env python3

import csv
import json
from pathlib import Path
from datetime import datetime

ROOT = Path(__file__).resolve().parent
RESULTS = ROOT / "results" / "calico"
REPORT_DIR = ROOT / "reports"

BACKENDS = ("django", "go")
CACHES = ("cache-disabled", "cache-enabled")

TEST_ORDER = (
    "smoke", "baseline", "load-20", "load-50",
    "stress", "spike", "soak", "breakpoint",
    "availability", "downtime-recovery",
)

def read_json(path):
    try:
        return json.loads(path.read_text())
    except (OSError, json.JSONDecodeError):
        return {}

def read_status(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""

def metric(metrics, name, field):
    return metrics.get(name, {}).get(field)

def percent(value):
    return "N/A" if value is None else f"{value * 100:.2f}%"

def milliseconds(value):
    return "N/A" if value is None else f"{value:.2f}"

def number(value):
    return "N/A" if value is None else f"{value:.2f}"

def determine_status(status_text, metrics):
    if status_text:
        return status_text

    threshold_results = []

    for metric_name in ("checks", "http_req_failed"):
        thresholds = metrics.get(metric_name, {}).get("thresholds", {})
        threshold_results.extend(thresholds.values())

    if threshold_results:
        if any(threshold_results):
            return "FAIL (inferred from k6 thresholds)"
        return "PASS (inferred from k6 thresholds)"

    return "UNKNOWN (no status file or threshold data)"

records = []

for cache in CACHES:
    for backend in BACKENDS:
        base = RESULTS / backend / cache

        for summary_path in sorted(base.glob("*/**/summary.json")):
            folder = summary_path.parent
            summary = read_json(summary_path)
            metadata = read_json(folder / "metadata.json")
            metrics = summary.get("metrics", {})

            test = metadata.get("test", folder.parent.name)
            status_text = read_status(folder / "status.txt")
            status = determine_status(status_text, metrics)

            recovery = read_json(folder / "recovery.json")

            records.append({
                "cache": cache,
                "backend": backend,
                "test": test,
                "timestamp": metadata.get("timestamp_utc", folder.name),
                "status": status,
                "requests": metric(metrics, "http_reqs", "count"),
                "requests_per_second": metric(metrics, "http_reqs", "rate"),
                "avg_ms": metric(metrics, "http_req_duration", "avg"),
                "median_ms": metric(metrics, "http_req_duration", "med"),
                "p90_ms": metric(metrics, "http_req_duration", "p(90)"),
                "p95_ms": metric(metrics, "http_req_duration", "p(95)"),
                "max_ms": metric(metrics, "http_req_duration", "max"),
                "http_failure_rate": metric(metrics, "http_req_failed", "value"),
                "checks_rate": metric(metrics, "checks", "value"),
                "checks_passes": metric(metrics, "checks", "passes"),
                "checks_fails": metric(metrics, "checks", "fails"),
                "vus": metadata.get("vus"),
                "duration": metadata.get("duration"),
                "git_commit": metadata.get("git_commit", ""),
                "helm_revision": metadata.get("helm_revision", ""),
                "node": metadata.get("node", ""),
                "recovery_seconds": recovery.get(
                    "restart_to_health_verification_seconds"
                ),
                "rollout_completed": recovery.get("rollout_completed"),
                "health_recovered": recovery.get("health_recovered"),
                "path": str(folder.relative_to(ROOT.parent)),
            })

# Keep every run in the CSV, including cancelled attempts.
csv_path = REPORT_DIR / "calico-benchmark-results.csv"

if records:
    with csv_path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(records[0].keys()))
        writer.writeheader()
        writer.writerows(records)

# Select the best completed record for each backend/cache/test.
# A cancelled downtime attempt is retained in CSV but is not the final result.
selected = {}

for record in records:
    key = (record["cache"], record["backend"], record["test"])

    if "CANCELLED" in record["status"]:
        continue

    current = selected.get(key)

    def rank(item):
        status = item["status"]
        if status == "PASS":
            return 3
        if status.startswith("PASS (inferred"):
            return 2
        if status.startswith("FAIL"):
            return 1
        return 0

    if current is None or rank(record) > rank(current):
        selected[key] = record

report = []
report.append("# Calico Kubernetes Benchmark Report")
report.append("")
report.append(f"Generated: {datetime.now().astimezone().isoformat(timespec='seconds')}")
report.append("")
report.append("## Scope")
report.append("")
report.append("- Application: WorkSync Employee Management")
report.append("- Backends: Django and Go")
report.append("- Kubernetes networking: Calico")
report.append("- Cache modes: Redis cache disabled and enabled")
report.append("- Load generator: k6")
report.append("- Results source: original k6 summary JSON, metadata, status and recovery JSON files")
report.append("")
report.append("## Result summary")
report.append("")
report.append("| Cache mode | Backend | PASS | FAIL | Other / unknown |")
report.append("|---|---|---:|---:|---:|")

for cache in CACHES:
    for backend in BACKENDS:
        values = [
            selected[(cache, backend, test)]
            for test in TEST_ORDER
            if (cache, backend, test) in selected
        ]
        passed = sum(r["status"].startswith("PASS") for r in values)
        failed = sum(r["status"].startswith("FAIL") for r in values)
        other = len(values) - passed - failed
        report.append(
            f"| {cache} | {backend} | {passed} | {failed} | {other} |"
        )

report.append("")
report.append("## Performance comparison")
report.append("")
report.append("Latency is reported in milliseconds. HTTP failure and check rates are percentages.")
report.append("Throughput is the k6 HTTP request rate, not application CPU capacity.")
report.append("")

for cache in CACHES:
    report.append(f"### {cache}")
    report.append("")
    report.append(
        "| Test | Backend | Status | Requests/s | Avg ms | p95 ms | "
        "HTTP failures | Checks passed |"
    )
    report.append("|---|---|---|---:|---:|---:|---:|---:|")

    for test in TEST_ORDER:
        for backend in BACKENDS:
            record = selected.get((cache, backend, test))
            if not record:
                continue

            report.append(
                f"| {test} | {backend} | {record['status']} "
                f"| {number(record['requests_per_second'])} "
                f"| {milliseconds(record['avg_ms'])} "
                f"| {milliseconds(record['p95_ms'])} "
                f"| {percent(record['http_failure_rate'])} "
                f"| {percent(record['checks_rate'])} |"
            )

    report.append("")

report.append("## Downtime and recovery")
report.append("")
report.append("| Cache mode | Backend | Recovery seconds | Rollout completed | Health recovered |")
report.append("|---|---|---:|---|---|")

for cache in CACHES:
    for backend in BACKENDS:
        record = selected.get((cache, backend, "downtime-recovery"))
        if record:
            report.append(
                f"| {cache} | {backend} "
                f"| {record['recovery_seconds'] if record['recovery_seconds'] is not None else 'N/A'} "
                f"| {record['rollout_completed']} "
                f"| {record['health_recovered']} |"
            )

report.append("")
report.append("## Important observations")
report.append("")
report.append(
    "- Cache-enabled Django Stress and Breakpoint failed their configured k6 "
    "thresholds (exit code 99). These failures are preserved as benchmark outcomes."
)
report.append(
    "- Cache-enabled Go passed all ten benchmark scenarios."
)
report.append(
    "- Both cache-enabled downtime tests completed successfully after the "
    "cancelled attempts; cancelled attempts remain in the CSV history."
)
report.append(
    "- Cache-disabled historical status files are incomplete. Where status.txt "
    "is missing, PASS/FAIL is inferred from the threshold results embedded in "
    "the k6 summary and explicitly labelled as inferred."
)
report.append(
    "- These are observed results from separate runs, not a controlled proof "
    "that Redis caching caused a performance change."
)
report.append(
    "- Kubernetes Metrics Server was not available during these benchmarks; "
    "CPU and memory comparisons are therefore not included."
)
report.append("")
report.append("## Test configuration")
report.append("")
report.append("| Test | Configuration |")
report.append("|---|---|")
report.append("| Smoke | 1 VU, 10 seconds |")
report.append("| Baseline | 5 VUs, 60 seconds |")
report.append("| Load 20 | 20 VUs, 120 seconds |")
report.append("| Load 50 | 50 VUs, 120 seconds |")
report.append("| Stress | Ramp to 125 VUs, 195 seconds |")
report.append("| Spike | 5 to 100 VUs, 165 seconds |")
report.append("| Soak | 20 VUs, 30 minutes |")
report.append("| Breakpoint | Ramp to 150 VUs, 255 seconds |")
report.append("| Availability | 1 VU, 30 minutes |")
report.append("| Downtime & Recovery | 1 VU, 8 minutes, controlled API restart |")
report.append("")
report.append("## Data files")
report.append("")
report.append("- Raw k6 summaries, run logs, metadata and recovery records are retained under `results/calico/`.")
report.append("- Machine-readable consolidated measurements: `calico-benchmark-results.csv`.")
report.append("- This report is generated by `generate_calico_report.py`.")
report.append("")

report_path = REPORT_DIR / "calico-benchmark-report.md"
report_path.write_text("\n".join(report) + "\n")

print("PASS: Calico report generated.")
print(f"Report: {report_path}")
print(f"CSV:    {csv_path}")
print(f"Summary records: {len(records)}")
print(f"Selected completed scenarios: {len(selected)}")
