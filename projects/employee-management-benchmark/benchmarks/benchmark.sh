#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(git rev-parse --show-toplevel)"
BENCH="$ROOT/projects/employee-management-benchmark/benchmarks"
NAMESPACE="employee-benchmark"
CNI="cilium"

CACHE="${CACHE:-cache-disabled}"
MODE="${1:-smoke}"
TARGET="${2:-both}"
AUTO_APPROVE_RESTART="${AUTO_APPROVE_RESTART:-false}"

case "$CACHE" in
  cache-enabled)  CACHE_ENABLED="true" ;;
  cache-disabled) CACHE_ENABLED="false" ;;
  *)
    echo "ERROR: CACHE must be cache-enabled or cache-disabled."
    echo "Example: CACHE=cache-enabled ./benchmark.sh smoke both"
    exit 1
    ;;
esac

if [[ "$AUTO_APPROVE_RESTART" != "true" && "$AUTO_APPROVE_RESTART" != "false" ]]; then
  echo "ERROR: AUTO_APPROVE_RESTART must be true or false."
  exit 1
fi

if [[ "$AUTO_APPROVE_RESTART" == "true" && "$MODE" != "downtime" ]]; then
  echo "ERROR: AUTO_APPROVE_RESTART is only allowed for downtime tests."
  exit 1
fi

case "$MODE" in
  smoke|baseline|load20|load50|stress|spike|soak|breakpoint|availability|downtime|all) ;;
  *)
    echo "Usage: $0 {smoke|baseline|load20|load50|stress|spike|soak|breakpoint|availability|downtime|all} {django|go|both}"
    exit 1
    ;;
esac

case "$TARGET" in
  django|go|both) ;;
  *)
    echo "ERROR: TARGET must be django, go, or both."
    exit 1
    ;;
esac

case "$MODE" in
  smoke)        TESTS=("smoke:1:10s:1") ;;
  baseline)     TESTS=("baseline:5:60s:1") ;;
  load20)       TESTS=("load-20:20:120s:1") ;;
  load50)       TESTS=("load-50:50:120s:1") ;;
  stress)       TESTS=("stress:125:195s:1") ;;
  spike)        TESTS=("spike:100:165s:0") ;;
  soak)         TESTS=("soak:20:30m:1") ;;
  breakpoint)   TESTS=("breakpoint:150:255s:1") ;;
  availability) TESTS=("availability:1:30m:1") ;;
  downtime)     TESTS=("downtime-recovery:1:8m:1") ;;
  all)
    TESTS=(
      "smoke:1:10s:1"
      "baseline:5:60s:1"
      "load-20:20:120s:1"
      "load-50:50:120s:1"
      "stress:125:195s:1"
      "spike:100:165s:0"
      "soak:20:30m:1"
      "breakpoint:150:255s:1"
      "availability:1:30m:1"
      "downtime-recovery:1:8m:1"
    )
    ;;
esac

for command in kubectl helm k6 curl python3; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "ERROR: Required command not found: $command"
    exit 1
  }
done

[[ -d "$BENCH/k6" ]] || {
  echo "ERROR: k6 workload directory not found: $BENCH/k6"
  exit 1
}

echo
echo "========== CILIUM BENCHMARK CONFIGURATION =========="
echo "CNI: $CNI"
echo "Cache mode: $CACHE (CACHE_ENABLED=$CACHE_ENABLED)"
echo "Mode: $MODE"
echo "Target: $TARGET"
echo "Results: $BENCH/results/$CNI"

# Confirm that this is the Cilium cluster; Calico results are never modified.
kubectl get daemonset cilium -n kube-system >/dev/null 2>&1 || {
  echo "ERROR: Cilium DaemonSet was not found in kube-system."
  exit 1
}

if [[ "$CACHE_ENABLED" == "true" ]]; then
  echo
  echo "========== VERIFY REDIS HA =========="
  redis_ready="$(
    kubectl get pods -n databases -o json |
      python3 -c '
import json, sys
data = json.load(sys.stdin)
ready = 0
for pod in data.get("items", []):
    if "redis-ha" not in pod["metadata"]["name"]:
        continue
    statuses = pod.get("status", {}).get("containerStatuses", [])
    if statuses and all(c.get("ready", False) for c in statuses):
        ready += 1
print(ready)
'
  )"
  if (( redis_ready < 2 )); then
    echo "ERROR: Redis HA has fewer than 2 ready pods (found: $redis_ready)."
    exit 1
  fi
  echo "Redis HA ready pods: $redis_ready"
fi

DJANGO_PASSWORD=""
GO_PASSWORD=""

if [[ "$MODE" != "downtime" ]]; then
  if [[ "$TARGET" == "django" || "$TARGET" == "both" ]]; then
    read -r -s -p "Django benchmark admin password: " DJANGO_PASSWORD
    echo
  fi

  if [[ "$TARGET" == "go" || "$TARGET" == "both" ]]; then
    read -r -s -p "Go benchmark admin password: " GO_PASSWORD
    echo
  fi
fi

configure_cache() {
  local backend="$1"
  local deployment="employee-$backend-api"
  local actual

  echo
  echo "========== CONFIGURE $backend CACHE MODE =========="
  echo "Requested CACHE_ENABLED=$CACHE_ENABLED"

  kubectl set env "deployment/$deployment" \
    "CACHE_ENABLED=$CACHE_ENABLED" \
    -n "$NAMESPACE"

  kubectl rollout status "deployment/$deployment" \
    -n "$NAMESPACE" --timeout=180s

  actual="$(
    kubectl get deployment "$deployment" -n "$NAMESPACE" \
      -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="CACHE_ENABLED")].value}'
  )"

  if [[ "$actual" != "$CACHE_ENABLED" ]]; then
    echo "ERROR: $backend deployment cache setting is '$actual', expected '$CACHE_ENABLED'."
    return 1
  fi

  echo "$backend cache mode confirmed: $actual"
}

run_backend() {
  local backend="$1"
  local password="$2"
  local base_url deployment
  local test name vus duration sleep_seconds workload
  local timestamp output_dir commit helm_revision node
  local k6_status backend_failed=0
  local recovery_success=0 rollout_success=0 restart_success=0
  local restart_started_epoch restart_completed_epoch
  local restart_started_utc restart_completed_utc
  local recovery_seconds redis_note

  if [[ "$backend" == "django" ]]; then
    base_url="http://192.168.122.21:30080"
  else
    base_url="http://192.168.122.21:30081"
  fi
  deployment="employee-$backend-api"

  if ! kubectl get deployment "$deployment" -n "$NAMESPACE" >/dev/null 2>&1; then
    echo "ERROR: Deployment $deployment was not found."
    return 1
  fi

  if ! configure_cache "$backend"; then
    echo "ERROR: Could not configure cache mode for $backend."
    return 1
  fi

  echo
  echo "========== VERIFY $backend FRONTEND NODEPORT =========="
  if ! curl --fail --silent --show-error "$base_url/health" >/dev/null; then
    echo "ERROR: $backend frontend NodePort health check failed."
    echo "Skipping this backend."
    return 1
  fi
  echo "Frontend NodePort is responding."

  for test in "${TESTS[@]}"; do
    IFS=: read -r name vus duration sleep_seconds <<< "$test"

    case "$name" in
      stress)            workload="$BENCH/k6/stress.js" ;;
      spike)             workload="$BENCH/k6/spike.js" ;;
      soak)              workload="$BENCH/k6/soak.js" ;;
      breakpoint)        workload="$BENCH/k6/breakpoint.js" ;;
      downtime-recovery) workload="$BENCH/k6/downtime.js" ;;
      *)                 workload="$BENCH/k6/read-only.js" ;;
    esac

    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    output_dir="$BENCH/results/$CNI/$backend/$CACHE/$name/$timestamp"
    mkdir -p "$output_dir"

    if [[ ! -f "$workload" ]]; then
      echo "ERROR: k6 workload not found: $workload"
      printf 'FAIL (workload missing)\n' > "$output_dir/status.txt"
      backend_failed=1
      continue
    fi

    commit="$(git -C "$ROOT" rev-parse HEAD)"
    helm_revision="$(
      helm list -n "$NAMESPACE" -o json |
        python3 -c 'import json,sys; d=json.load(sys.stdin); print(d[0]["revision"] if d else "unknown")'
    )"
    node="$(
      kubectl get pods -n "$NAMESPACE" -o wide --no-headers |
        awk -v prefix="employee-$backend-api-" '$1 ~ "^" prefix {print $7; exit}'
    )"

    cat > "$output_dir/metadata.json" <<EOF_METADATA
{
  "timestamp_utc": "$timestamp",
  "cni": "$CNI",
  "backend": "$backend",
  "cache": "$CACHE",
  "cache_enabled": $CACHE_ENABLED,
  "redis": "redis-ha",
  "test": "$name",
  "vus": $vus,
  "duration": "$duration",
  "sleep_seconds": $sleep_seconds,
  "git_commit": "$commit",
  "helm_revision": "$helm_revision",
  "node": "${node:-unknown}",
  "frontend_base_url": "$base_url"
}
EOF_METADATA

    kubectl get pods -n "$NAMESPACE" -o wide > "$output_dir/pods.txt"

    echo
    echo "========== $backend / $name / $CACHE =========="
    echo "CNI: $CNI"
    echo "VUs: $vus"
    echo "Duration: $duration"
    echo "Output: $output_dir"
    echo

    if [[ "$name" == "downtime-recovery" ]]; then
      echo "========== START DOWNTIME MONITOR =========="
      echo "k6 monitors the frontend NodePort health endpoint."
      echo "API recovery is measured separately using Deployment rollout readiness."
      echo "The API deployment will restart only after confirmation."

      BASE_URL="$base_url" \
      DURATION="$duration" \
        k6 run \
          --summary-export "$output_dir/summary.json" \
          --tag "backend=$backend" \
          --tag "cni=$CNI" \
          --tag "cache=$CACHE" \
          --tag "test=$name" \
          "$workload" > "$output_dir/run.log" 2>&1 &
      local k6_pid=$!

      sleep 30

      if ! kill -0 "$k6_pid" 2>/dev/null; then
        echo "ERROR: k6 monitoring stopped before the restart."
        wait "$k6_pid" || true
        cat "$output_dir/run.log"
        printf 'FAIL (monitor stopped before restart)\n' > "$output_dir/status.txt"
        backend_failed=1
        continue
      fi

      echo
      echo "========== CONFIRM CONTROLLED API RESTART =========="
      echo "Backend: $backend"
      echo "Deployment: $deployment"
      echo "Namespace: $NAMESPACE"
      echo "Only this API deployment will be restarted."
      echo "PostgreSQL, Redis, frontends and Cilium will not be touched."
      echo

      if [[ "$AUTO_APPROVE_RESTART" == "true" ]]; then
        confirmation="RESTART-$backend"
        echo "Automatic restart approval enabled: $confirmation"
      else
        read -r -p "Type RESTART-$backend to continue: " confirmation
      fi

      if [[ "$confirmation" != "RESTART-$backend" ]]; then
        echo "Restart cancelled. Stopping this test."
        kill "$k6_pid" 2>/dev/null || true
        wait "$k6_pid" || true
        cat "$output_dir/run.log"
        printf 'CANCELLED (restart not approved)\n' > "$output_dir/status.txt"
        backend_failed=1
        continue
      fi

      restart_started_epoch="$(date +%s)"
      restart_started_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

      echo
      echo "========== RESTARTING $deployment =========="

      if kubectl rollout restart "deployment/$deployment" -n "$NAMESPACE" \
        2>&1 | tee "$output_dir/restart.log"; then
        restart_success=1

        if kubectl rollout status "deployment/$deployment" \
          -n "$NAMESPACE" --timeout=180s \
          2>&1 | tee -a "$output_dir/restart.log"; then
          rollout_success=1
          recovery_success=1
        else
          echo "ERROR: Deployment did not become Available within 180 seconds."
          backend_failed=1
        fi
      else
        echo "ERROR: kubectl rollout restart failed."
        backend_failed=1
      fi

      restart_completed_epoch="$(date +%s)"
      restart_completed_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      recovery_seconds=$((restart_completed_epoch - restart_started_epoch))

      cat > "$output_dir/recovery.json" <<EOF_RECOVERY
{
  "backend": "$backend",
  "deployment": "$deployment",
  "restart_started_utc": "$restart_started_utc",
  "deployment_available_utc": "$restart_completed_utc",
  "restart_to_deployment_available_seconds": $recovery_seconds,
  "restart_command_succeeded": $([[ "$restart_success" -eq 1 ]] && echo true || echo false),
  "rollout_completed": $([[ "$rollout_success" -eq 1 ]] && echo true || echo false),
  "deployment_available": $([[ "$recovery_success" -eq 1 ]] && echo true || echo false),
  "k6_monitor_target": "frontend_nodeport_health"
}
EOF_RECOVERY

      kubectl get pods -n "$NAMESPACE" -o wide > "$output_dir/pods-after-restart.txt"

      echo
      echo "========== WAIT FOR K6 MONITOR =========="
      k6_status=0
      wait "$k6_pid" || k6_status=$?
      cat "$output_dir/run.log"

      if [[ "$k6_status" -ne 0 ]]; then
        echo "WARNING: k6 monitoring exited with code $k6_status."
        backend_failed=1
      fi

      if [[ "$restart_success" -eq 1 && "$rollout_success" -eq 1 &&
            "$recovery_success" -eq 1 && "$k6_status" -eq 0 ]]; then
        printf 'PASS\n' > "$output_dir/status.txt"
      else
        printf 'FAIL\n' > "$output_dir/status.txt"
      fi

    else
      if BASE_URL="$base_url" \
        EMAIL="benchmark.admin@example.com" \
        K6_PASSWORD="$password" \
        BACKEND="$backend" \
        VUS="$vus" \
        DURATION="$duration" \
        SLEEP_SECONDS="$sleep_seconds" \
        k6 run \
          --summary-export "$output_dir/summary.json" \
          --tag "backend=$backend" \
          --tag "cni=$CNI" \
          --tag "cache=$CACHE" \
          --tag "test=$name" \
          "$workload" 2>&1 | tee "$output_dir/run.log"; then
        k6_status=0
      else
        k6_status=$?
        backend_failed=1
        echo "WARNING: $backend / $name failed (k6 exit code: $k6_status)."
        echo "The runner will continue."
      fi

      if [[ "$k6_status" -eq 0 ]]; then
        printf 'PASS\n' > "$output_dir/status.txt"
      else
        printf 'FAIL (k6 exit code: %s)\n' "$k6_status" > "$output_dir/status.txt"
      fi
    fi

    echo
    echo "Completed: $backend / $name"
    echo "Saved: $output_dir"
  done

  return "$backend_failed"
}

OVERALL_STATUS=0

if [[ "$TARGET" == "django" || "$TARGET" == "both" ]]; then
  if run_backend django "$DJANGO_PASSWORD"; then
    echo "Django backend: all selected tests passed."
  else
    echo "Django backend: one or more tests failed."
    OVERALL_STATUS=1
  fi
fi

if [[ "$TARGET" == "go" || "$TARGET" == "both" ]]; then
  if run_backend go "$GO_PASSWORD"; then
    echo "Go backend: all selected tests passed."
  else
    echo "Go backend: one or more tests failed."
    OVERALL_STATUS=1
  fi
fi

unset DJANGO_PASSWORD GO_PASSWORD

echo
echo "========== CILIUM BENCHMARK RUN COMPLETED =========="
echo "CNI: $CNI"
echo "Cache: $CACHE"
echo "Results: $BENCH/results/$CNI"

if [[ "$OVERALL_STATUS" -eq 0 ]]; then
  echo "Overall result: PASS"
else
  echo "Overall result: FAIL — inspect individual status.txt and run.log files."
fi

exit "$OVERALL_STATUS"
