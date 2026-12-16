#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(git rev-parse --show-toplevel)"
BENCH="$ROOT/projects/employee-management-benchmark/benchmarks"
SCRIPT="$BENCH/k6/read-only.js"

CNI="calico"
CACHE="${CACHE:-cache-disabled}"
NAMESPACE="employee-benchmark"

MODE="${1:-smoke}"
TARGET="${2:-both}"
AUTO_APPROVE_RESTART="${AUTO_APPROVE_RESTART:-false}"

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
    echo "Backend must be django, go, or both."
    exit 1
    ;;
esac

case "$MODE" in
  stress)      SCRIPT="$BENCH/k6/stress.js" ;;
  spike)       SCRIPT="$BENCH/k6/spike.js" ;;
  soak)        SCRIPT="$BENCH/k6/soak.js" ;;
  breakpoint)  SCRIPT="$BENCH/k6/breakpoint.js" ;;
  downtime)    SCRIPT="$BENCH/k6/downtime.js" ;;
esac

if [[ ! -f "$SCRIPT" ]]; then
  echo "ERROR: k6 workload not found: $SCRIPT"
  exit 1
fi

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

echo
echo "========== BENCHMARK CONFIGURATION =========="
echo "CNI: $CNI"
echo "Cache: $CACHE"
echo "Mode: $MODE"
echo "Target: $TARGET"
echo "Workload: selected individually for each test"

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

run_backend() {
  local backend="$1"
  local password="$2"
  local base_url deployment
  local test name vus duration sleep_seconds workload
  local timestamp output_dir commit helm_revision node
  local k6_status backend_failed=0
  local recovery_success=0
  local restart_started_epoch restart_completed_epoch
  local restart_started_utc restart_completed_utc
  local recovery_seconds

  if [[ "$backend" == "django" ]]; then
    base_url="http://192.168.122.21:30080"
  else
    base_url="http://192.168.122.21:30081"
  fi

  deployment="employee-$backend-api"

  echo
  echo "========== VERIFY $backend HEALTH =========="

  if ! curl --fail --silent --show-error "$base_url/health"; then
    echo
    echo "ERROR: $backend health check failed. Skipping its tests."
    return 1
  fi
  echo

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

    if [[ ! -f "$workload" ]]; then
      echo "ERROR: k6 workload not found: $workload"
      printf 'FAIL (workload missing)\\n' > "$BENCH/results/$CNI/$backend/$CACHE/$name/status.txt"
      backend_failed=1
      continue
    fi

    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    output_dir="$BENCH/results/$CNI/$backend/$CACHE/$name/$timestamp"
    mkdir -p "$output_dir"

    commit="$(git -C "$ROOT" rev-parse HEAD)"

    helm_revision="$(
      helm list -n "$NAMESPACE" -o json |
      python3 -c 'import json,sys; d=json.load(sys.stdin); print(d[0]["revision"] if d else "unknown")'
    )"

    node="$(
      kubectl get pods -n "$NAMESPACE" -o wide |
      grep "employee-$backend-api-" |
      awk '{print $7}' |
      head -n 1 || true
    )"

    cat > "$output_dir/metadata.json" <<EOF_METADATA
{
  "timestamp_utc": "$timestamp",
  "cni": "$CNI",
  "backend": "$backend",
  "cache": "$CACHE",
  "test": "$name",
  "vus": $vus,
  "duration": "$duration",
  "sleep_seconds": $sleep_seconds,
  "git_commit": "$commit",
  "helm_revision": "$helm_revision",
  "node": "${node:-unknown}"
}
EOF_METADATA

    kubectl get pods -n "$NAMESPACE" -o wide > "$output_dir/pods.txt"

    echo
    echo "========== $backend / $name =========="
    echo "VUs: $vus"
    echo "Duration: $duration"
    echo "Output: $output_dir"
    echo

    if [[ "$name" == "downtime-recovery" ]]; then
      echo "========== START CONTINUOUS HEALTH MONITORING =========="
      echo "Monitoring will run for 30 seconds before the restart."
      echo "The API deployment will be restarted only after confirmation."

      (
        set -o pipefail
        BASE_URL="$base_url" \
        DURATION="$duration" \
          k6 run \
            --summary-export "$output_dir/summary.json" \
            --tag "backend=$backend" \
            --tag "cni=$CNI" \
            --tag "cache=$CACHE" \
            --tag "test=$name" \
            "$workload" 2>&1 | tee "$output_dir/run.log"
      ) &
      local k6_pid=$!

      sleep 30

      if ! kill -0 "$k6_pid" 2>/dev/null; then
        echo "ERROR: k6 monitoring stopped before the restart."
        wait "$k6_pid" || true
        printf 'FAIL (monitor stopped before restart)\n' > "$output_dir/status.txt"
        backend_failed=1
        continue
      fi

      echo
      echo "========== CONFIRM CONTROLLED API RESTART =========="
      echo "Backend: $backend"
      echo "Deployment: $deployment"
      echo "Namespace: $NAMESPACE"
      echo
      echo "Only this API deployment will be restarted."
      echo "PostgreSQL, Redis, frontends and Kubernetes networking will not be touched."
      echo

      if [[ "$AUTO_APPROVE_RESTART" == "true" ]]; then
        confirmation="RESTART-$backend"
        echo "Automatic restart approval enabled."
        echo "Approved: $confirmation"
      else
        read -r -p "Type RESTART-$backend to continue: " confirmation
      fi

      if [[ "$confirmation" != "RESTART-$backend" ]]; then
        echo "Restart cancelled. Stopping this test."
        kill "$k6_pid" 2>/dev/null || true
        wait "$k6_pid" || true
        printf 'CANCELLED (restart not approved)\n' > "$output_dir/status.txt"
        backend_failed=1
        continue
      fi

      restart_started_epoch="$(date +%s)"
      restart_started_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

      echo
      echo "========== RESTARTING $deployment =========="
      echo "Started: $restart_started_utc"

      rollout_success=0
      restart_success=0

      if kubectl rollout restart "deployment/$deployment" -n "$NAMESPACE" \
        2>&1 | tee "$output_dir/restart.log"; then

        restart_success=1

        echo
        echo "========== WAITING FOR DEPLOYMENT ROLLOUT =========="

        if kubectl rollout status "deployment/$deployment" \
          -n "$NAMESPACE" --timeout=180s \
          2>&1 | tee -a "$output_dir/restart.log"; then
          rollout_success=1
        else
          echo "WARNING: Rollout status did not complete within 180 seconds."
          echo "Continuing with independent API health checks."
        fi

        echo
        echo "========== VERIFY API HEALTH RECOVERY =========="

        for attempt in {1..60}; do
          if curl --fail --silent "$base_url/health" >/dev/null; then
            recovery_success=1
            break
          fi
          sleep 1
        done
      else
        echo "ERROR: kubectl rollout restart failed."
      fi

      restart_completed_epoch="$(date +%s)"
      restart_completed_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      recovery_seconds=$((restart_completed_epoch - restart_started_epoch))

      cat > "$output_dir/recovery.json" <<EOF_RECOVERY
{
  "backend": "$backend",
  "deployment": "$deployment",
  "restart_started_utc": "$restart_started_utc",
  "health_recovered_or_timeout_utc": "$restart_completed_utc",
  "restart_to_health_verification_seconds": $recovery_seconds,
  "restart_command_succeeded": $([[ "$restart_success" -eq 1 ]] && echo true || echo false),
  "rollout_completed": $([[ "$rollout_success" -eq 1 ]] && echo true || echo false),
  "health_recovered": $([[ "$recovery_success" -eq 1 ]] && echo true || echo false)
}
EOF_RECOVERY

      kubectl get pods -n "$NAMESPACE" -o wide \
        > "$output_dir/pods-after-restart.txt"

      if [[ "$recovery_success" -eq 1 ]]; then
        echo "API health recovered after approximately $recovery_seconds seconds."
      else
        echo "ERROR: API health did not recover within the allowed time."
        backend_failed=1
      fi

      echo
      echo "========== WAIT FOR MONITORING TO FINISH =========="
      k6_status=0
      wait "$k6_pid" || k6_status=$?

      if [[ "$k6_status" -ne 0 ]]; then
        echo "WARNING: k6 monitoring exited with code $k6_status."
        backend_failed=1
      fi

      if [[ "$restart_success" -eq 1 && "$recovery_success" -eq 1 && "$k6_status" -eq 0 ]]; then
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
echo "========== BENCHMARK RUN COMPLETED =========="
echo "Results: $BENCH/results/$CNI"

if [[ "$OVERALL_STATUS" -eq 0 ]]; then
  echo "Overall result: PASS"
else
  echo "Overall result: FAIL — inspect individual status.txt and run.log files."
fi

exit "$OVERALL_STATUS"
