#!/usr/bin/env python3
"""Build a matched Calico/Cilium comparison from the archived k6 run artifacts."""

from __future__ import annotations

import csv
import json
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent
RESULTS = ROOT / "results"
REPORTS = ROOT / "reports"
CNI_ORDER = ("calico", "cilium")
BACKENDS = ("django", "go")
CACHES = ("cache-disabled", "cache-enabled")
TEST_ORDER = (
    "smoke",
    "baseline",
    "load-20",
    "load-50",
    "stress",
    "spike",
    "soak",
    "breakpoint",
    "availability",
    "downtime-recovery",
)


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text())
        return value if isinstance(value, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def read_text(path: Path) -> str:
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def threshold_failure(metrics: dict[str, Any]) -> bool | None:
    found = []
    for metric in metrics.values():
        for result in metric.get("thresholds", {}).values():
            if isinstance(result, bool):
                found.append(result)
    if not found:
        return None
    # In the saved k6 exports, true indicates that the threshold failed.
    return any(found)


def run_record(cni: str, summary_path: Path) -> dict[str, Any]:
    folder = summary_path.parent
    metadata = read_json(folder / "metadata.json")
    relative_parts = folder.relative_to(RESULTS / cni).parts
    summary = read_json(summary_path)
    metrics = summary.get("metrics", {})
    status_text = read_text(folder / "status.txt")
    failed_threshold = threshold_failure(metrics)

    if status_text:
        status = status_text
    elif failed_threshold is True:
        status = "FAIL (inferred from k6 thresholds)"
    elif failed_threshold is False:
        status = "PASS (inferred from k6 thresholds)"
    else:
        status = "UNKNOWN (no status or threshold data)"

    timestamp = metadata.get("timestamp_utc") or folder.name
    return {
        "cni": cni,
        "backend": metadata.get("backend", relative_parts[0] if len(relative_parts) > 0 else ""),
        "cache": metadata.get("cache", relative_parts[1] if len(relative_parts) > 1 else ""),
        "test": metadata.get("test", relative_parts[2] if len(relative_parts) > 2 else ""),
        "timestamp": timestamp,
        "status": status,
        "threshold_failure": failed_threshold,
        "rps": metrics.get("http_reqs", {}).get("rate"),
        "requests": metrics.get("http_reqs", {}).get("count"),
        "avg_ms": metrics.get("http_req_duration", {}).get("avg"),
        "p95_ms": metrics.get("http_req_duration", {}).get("p(95)"),
        "http_failure_rate": metrics.get("http_req_failed", {}).get("value"),
        "checks_rate": metrics.get("checks", {}).get("value"),
        "vus": metadata.get("vus"),
        "duration": metadata.get("duration"),
        "node": metadata.get("node", ""),
        "git_commit": metadata.get("git_commit", ""),
        "helm_revision": metadata.get("helm_revision", ""),
        "path": folder.relative_to(ROOT.parent).as_posix(),
    }


def is_cancelled(record: dict[str, Any]) -> bool:
    return "CANCELLED" in record["status"].upper()


def is_failure(record: dict[str, Any]) -> bool:
    return "FAIL" in record["status"].upper()


def select_latest_completed(records: list[dict[str, Any]]) -> dict[str, Any] | None:
    completed = [record for record in records if not is_cancelled(record)]
    if not completed:
        return None
    return max(completed, key=lambda record: str(record["timestamp"]))


def pct_change(new: Any, old: Any) -> float | None:
    if new is None or old is None:
        return None
    try:
        old_value = float(old)
        new_value = float(new)
    except (TypeError, ValueError):
        return None
    if old_value == 0:
        return None
    return ((new_value - old_value) / old_value) * 100.0


def fmt(value: Any, digits: int = 2) -> str:
    if value is None:
        return "N/A"
    try:
        return f"{float(value):.{digits}f}"
    except (TypeError, ValueError):
        return "N/A"


def fmt_pct(value: Any) -> str:
    if value is None:
        return "N/A"
    return f"{float(value) * 100:.2f}%"


def status_counts(records: list[dict[str, Any]]) -> Counter:
    counts: Counter = Counter()
    for record in records:
        status = record["status"]
        if "UNKNOWN" in status:
            counts["unknown"] += 1
        elif is_failure(record):
            counts["fail"] += 1
        else:
            counts["pass"] += 1
    return counts


def generate() -> tuple[Path, Path]:
    REPORTS.mkdir(parents=True, exist_ok=True)
    attempts: dict[tuple[str, str, str, str], list[dict[str, Any]]] = defaultdict(list)
    total_attempts: Counter = Counter()

    for cni in CNI_ORDER:
        result_root = RESULTS / cni
        if not result_root.exists():
            continue
        for summary_path in result_root.rglob("summary.json"):
            record = run_record(cni, summary_path)
            key = (cni, record["backend"], record["cache"], record["test"])
            attempts[key].append(record)
            total_attempts[cni] += 1

    selected: dict[tuple[str, str, str, str], dict[str, Any]] = {}
    for cni in CNI_ORDER:
        for backend in BACKENDS:
            for cache in CACHES:
                for test in TEST_ORDER:
                    key = (cni, backend, cache, test)
                    record = select_latest_completed(attempts.get(key, []))
                    if record:
                        selected[key] = record

    comparisons: list[dict[str, Any]] = []
    for backend in BACKENDS:
        for cache in CACHES:
            for test in TEST_ORDER:
                calico = selected.get(("calico", backend, cache, test))
                cilium = selected.get(("cilium", backend, cache, test))
                if not calico or not cilium:
                    continue
                comparisons.append({
                    "backend": backend,
                    "cache": cache,
                    "test": test,
                    "calico_status": calico["status"],
                    "cilium_status": cilium["status"],
                    "calico_timestamp": calico["timestamp"],
                    "cilium_timestamp": cilium["timestamp"],
                    "calico_requests_per_second": calico["rps"],
                    "cilium_requests_per_second": cilium["rps"],
                    "rps_change_percent": pct_change(cilium["rps"], calico["rps"]),
                    "calico_avg_ms": calico["avg_ms"],
                    "cilium_avg_ms": cilium["avg_ms"],
                    "avg_change_percent": pct_change(cilium["avg_ms"], calico["avg_ms"]),
                    "calico_p95_ms": calico["p95_ms"],
                    "cilium_p95_ms": cilium["p95_ms"],
                    "p95_change_percent": pct_change(cilium["p95_ms"], calico["p95_ms"]),
                    "calico_http_failure_rate": calico["http_failure_rate"],
                    "cilium_http_failure_rate": cilium["http_failure_rate"],
                    "calico_checks_rate": calico["checks_rate"],
                    "cilium_checks_rate": cilium["checks_rate"],
                    "calico_run_path": calico["path"],
                    "cilium_run_path": cilium["path"],
                    "calico_git_commit": calico["git_commit"],
                    "cilium_git_commit": cilium["git_commit"],
                    "calico_helm_revision": calico["helm_revision"],
                    "cilium_helm_revision": cilium["helm_revision"],
                    "calico_node_metadata": calico["node"],
                    "cilium_node_metadata": cilium["node"],
                })

    csv_path = REPORTS / "cni-comparison-results.csv"
    if comparisons:
        with csv_path.open("w", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(comparisons[0].keys()))
            writer.writeheader()
            writer.writerows(comparisons)

    report: list[str] = []
    report.append("# Calico and Cilium WorkSync Benchmark Comparison")
    report.append("")
    report.append(f"Generated: {datetime.now(timezone.utc).isoformat(timespec='seconds')}")
    report.append("")
    report.append("## Scope and selection method")
    report.append("")
    report.append("- Application: WorkSync Employee Management.")
    report.append("- Backends: Django and Go.")
    report.append("- Cache modes: Redis cache disabled and enabled.")
    report.append("- Load generator: k6.")
    report.append("- Calico results: original campaign archived under results/calico.")
    report.append("- Cilium results: later campaign archived under results/cilium.")
    report.append("- For each CNI/backend/cache/test combination, the report selects the latest completed run. Cancelled downtime attempts are excluded from the selected comparison but remain in the raw archive.")
    report.append("- A missing status.txt is inferred from the saved k6 threshold results and labelled as inferred.")
    report.append("")
    report.append("| CNI | Archived summary attempts | Selected completed cases |")
    report.append("|---|---:|---:|")
    for cni in CNI_ORDER:
        count = sum(1 for key in selected if key[0] == cni)
        report.append(f"| {cni} | {total_attempts[cni]} | {count} |")
    report.append("")
    report.append("The comparison should contain 40 matched cases: 2 backends × 2 cache modes × 10 workload profiles. If it contains fewer, inspect the missing raw run directories before drawing conclusions.")
    report.append("")
    report.append("## Result counts")
    report.append("")
    report.append("| CNI | Backend | Cache mode | PASS | FAIL | Unknown |")
    report.append("|---|---|---|---:|---:|---:|")
    for cni in CNI_ORDER:
        for backend in BACKENDS:
            for cache in CACHES:
                group = [selected[(cni, backend, cache, test)] for test in TEST_ORDER if (cni, backend, cache, test) in selected]
                counts = status_counts(group)
                report.append(f"| {cni} | {backend} | {cache} | {counts['pass']} | {counts['fail']} | {counts['unknown']} |")
    report.append("")
    report.append("## Matched performance results")
    report.append("")
    report.append("Requests/s is the k6 HTTP request rate, not completed user iterations. Mean and p95 latency are milliseconds across the HTTP requests measured by k6. A higher request rate is not a positive result when the run also has a high failure rate.")
    report.append("")
    report.append("Percentage changes below are calculated as (Cilium − Calico) / Calico. For latency, a negative percentage means the selected Cilium run had a lower value. These are descriptive differences between separate campaigns, not a causal estimate of CNI overhead.")
    report.append("")
    for backend in BACKENDS:
        for cache in CACHES:
            report.append(f"### {backend.title()} — {cache}")
            report.append("")
            report.append("| Test | Calico status | Cilium status | Calico req/s | Cilium req/s | RPS Δ | Calico avg ms | Cilium avg ms | Avg Δ | Calico p95 ms | Cilium p95 ms | p95 Δ | Cilium HTTP fail | Cilium checks |")
            report.append("|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
            for row in comparisons:
                if row["backend"] != backend or row["cache"] != cache:
                    continue
                calico_status = row["calico_status"].replace("|", "/")
                cilium_status = row["cilium_status"].replace("|", "/")
                report.append(
                    f"| {row['test']} | {calico_status} | {cilium_status} "
                    f"| {fmt(row['calico_requests_per_second'])} | {fmt(row['cilium_requests_per_second'])} "
                    f"| {fmt(row['rps_change_percent'], 1)}% "
                    f"| {fmt(row['calico_avg_ms'])} | {fmt(row['cilium_avg_ms'])} "
                    f"| {fmt(row['avg_change_percent'], 1)}% "
                    f"| {fmt(row['calico_p95_ms'])} | {fmt(row['cilium_p95_ms'])} "
                    f"| {fmt(row['p95_change_percent'], 1)}% "
                    f"| {fmt_pct(row['cilium_http_failure_rate'])} | {fmt_pct(row['cilium_checks_rate'])} |"
                )
            report.append("")

    report.append("## Interpretation")
    report.append("")
    report.append("### Go backend")
    report.append("")
    report.append("The selected Go runs pass all ten profiles in both cache modes under both CNIs. The Cilium campaign shows higher request rates in several profiles and lower mean latency in many of the matched comparisons. This is an observation about these two campaigns, not proof that Cilium alone caused the differences.")
    report.append("")
    report.append("### Django backend")
    report.append("")
    report.append("The selected Cilium Django runs fail more high-concurrency profiles than the selected Calico runs. In the cache-disabled Cilium campaign, stress, spike, and breakpoint fail their k6 thresholds. In the cache-enabled Cilium campaign, load-50, stress, spike, and breakpoint fail. The corresponding Cilium runs show high HTTP failure rates and reduced check pass rates. These failures must not be hidden by their higher request-rate figures: failed requests still contribute to HTTP request rate.")
    report.append("")
    report.append("At moderate load, Django's cache-disabled load-20 and load-50 request rates and average latency are very close between the campaigns. That is a useful matched observation, but the broader high-load behavior is inconsistent.")
    report.append("")
    report.append("### Cache mode")
    report.append("")
    report.append("Cache-enabled and cache-disabled runs are separate test conditions. The report compares like cache modes across CNI campaigns; it does not claim that enabling Redis caused the observed differences. Cache state, Redis readiness, data contents, and the application configuration can all affect results.")
    report.append("")
    report.append("## Comparability limits")
    report.append("")
    report.append("1. **Different campaign dates.** Calico runs are from 15–16 December 2026; Cilium runs are from 19–21 December 2026. They were not an interleaved A/B test.")
    report.append("2. **Different application revisions.** Calico metadata records Git commit b944603dada07447f658948fe181301c05a8818d; selected Cilium metadata records 07821c6794557eb04202841f0c2eedb154faa94a. The backend and benchmark code therefore changed between campaigns.")
    report.append("3. **Different Helm revisions.** Calico cache-disabled and cache-enabled runs use recorded Helm revisions 4 and 5 respectively; the selected Cilium runs use revision 5. A revision number is meaningful only within its release history.")
    report.append("4. **Resource budgets differ between the application backends.** The checked-in chart gives Django and Go different memory requests and limits. This affects backend-vs-backend interpretation.")
    report.append("5. **Separate databases.** Django and Go use employee_django and employee_go. The runner does not verify equal row counts, indexes, or data distributions.")
    report.append("6. **Application Pod placement is not the whole topology.** Run metadata generally places the APIs on k8s-worker-01, but metadata node fields are unreliable in some archived records. Each run's pods.txt is the better evidence. Database and Redis placement/roles should also be inspected per run; the report does not assume they were identical.")
    report.append("7. **No comparable CPU/memory series.** The archived k6 summaries measure HTTP behavior. The Calico campaign predates the Metrics Server installation, and the archive does not contain comparable node/pod CPU and memory time series for both campaigns.")
    report.append("8. **Cilium observability setting.** Hubble was temporarily disabled during the Cilium benchmark campaign to reduce observability overhead, then enabled again. Keep this in mind when interpreting the captured environment.")
    report.append("9. **Read-oriented workload.** The k6 profiles repeatedly call administrator dashboard and list endpoints. They do not represent a balanced mix of employee clock-in, clock-out, leave submission, and administrator write operations.")
    report.append("10. **Not a network-only benchmark.** k6 measures the complete browser/API/application/database request path. It does not isolate packet forwarding cost, eBPF datapath latency, or CNI throughput.")
    report.append("11. **Rerun selection.** The Cilium archive includes multiple attempts for many profiles. This report selects the latest completed attempt, not the fastest or best attempt. All attempts remain available under results/cilium.")
    report.append("12. **Calico status inference.** Some Calico cache-disabled runs lack status.txt. The report infers their result from exported k6 threshold outcomes and labels those statuses as inferred.")
    report.append("")
    report.append("## What this report supports")
    report.append("")
    report.append("- It supports a descriptive comparison of the archived WorkSync request behavior under the two CNI campaigns.")
    report.append("- It shows that the Go backend passed the selected profiles in both campaigns.")
    report.append("- It shows that selected Cilium Django high-concurrency runs had substantially higher failure rates in several profiles.")
    report.append("- It does not establish that Cilium is universally faster or slower than Calico.")
    report.append("- It does not isolate CNI overhead from application revision, data, resource, cache, and timing differences.")
    report.append("")
    report.append("## How to regenerate")
    report.append("")
    report.append("Run from this directory:")
    report.append("")
    report.append("~~~bash")
    report.append("python3 generate_cni_comparison_report.py")
    report.append("~~~")
    report.append("")
    report.append("The generator reads the raw run metadata, k6 summaries, and status files. It writes:")
    report.append("")
    report.append("- reports/cni-comparison-report.md")
    report.append("- reports/cni-comparison-results.csv")
    report.append("")
    report.append("Raw run records remain the source of truth. Do not delete individual result folders after generating the report.")
    report.append("")
    report.append("## Raw results and related documentation")
    report.append("")
    report.append("- Calico raw results: <code>results/calico/</code>")
    report.append("- Cilium raw results: <code>results/cilium/</code>")
    report.append("- Existing Calico-only report: <code>reports/calico-benchmark-report.md</code>")
    report.append("- Benchmark runner and k6 profiles: <code>benchmark.sh</code> and <code>k6/</code>")
    report.append("- [WorkSync application and benchmarking guide](../../../docs/work-sync-application-and-benchmarking.md)")
    report.append("- [Cilium networking and Hubble guide](../../../docs/cilium-networking-and-hubble.md)")
    report.append("")

    report_path = REPORTS / "cni-comparison-report.md"
    report_path.write_text("\n".join(report) + "\n")
    return report_path, csv_path


if __name__ == "__main__":
    md, csv_file = generate()
    print("PASS: CNI comparison report generated.")
    print(f"Report: {md}")
    print(f"CSV:    {csv_file}")
