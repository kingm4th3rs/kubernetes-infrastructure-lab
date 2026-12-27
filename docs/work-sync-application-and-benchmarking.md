# WorkSync Application Deployment and Backend Benchmarking

This guide connects the WorkSync employee-management application to the Kubernetes platform. It explains the shared frontend architecture, the Django and Go backend implementations, the API compatibility work, Helm deployment, and the k6 benchmark process.

For the application feature overview, complete API table, source layout, and project-specific reference, start with the [WorkSync project README](../projects/employee-management-benchmark/README.md). For a concise end-to-end deployment sequence, use the repository [Quick Start](../QUICKSTART.md).

> **Configuration reference:** the checked-in source and Helm files describe the repository state. The infrastructure snapshot used for this guide was captured on 22 December 2026. Verify the live release before assuming image tags, Pod placement, environment variables, or readiness state are unchanged.

## 1. What is being compared

WorkSync is one application with two implementations of its backend:

- Django REST Framework (Python).
- Go with Gin and GORM.

Both backends provide the same main user workflows and API route set. The application uses one shared React/TypeScript frontend source tree.

The benchmark is intended to compare the behavior of these backend implementations and their operation under different Kubernetes CNI and cache configurations. It is not intended to compare two different frontends.

## 2. One shared frontend

All frontend pages and components live under:

<code>projects/employee-management-benchmark/frontend/</code>

The source includes:

- Login and registration pages.
- Employee dashboard, attendance, leave, and profile pages.
- Administrator dashboard, employees, attendance, leave review, and profile pages.
- One Axios client and endpoint helper modules.
- One authentication context and protected-route implementation.

The React application does not have a Django-specific set of pages and a Go-specific set of pages. The same page code calls the same API paths whichever backend is behind the frontend.

### 2.1 Why Kubernetes still has two frontend Deployments

The current Helm chart deploys two frontend workloads:

| Frontend Deployment | Image reference | Nginx ConfigMap | NodePort |
|---|---|---|---:|
| <code>employee-django-frontend</code> | <code>employee-django-frontend:1.0.1</code> | <code>employee-django-nginx</code> | 30080 |
| <code>employee-go-frontend</code> | <code>employee-go-frontend:1.0.1</code> | <code>employee-go-nginx</code> | 30081 |

The two image references are built from the same source directory. The separate Deployments give the benchmark two independent browser entry points and allow each Nginx instance to route API calls to its corresponding backend.

The Helm ConfigMaps contain the backend-specific reverse proxies:

~~~nginx
# Django frontend ConfigMap
location /api/ {
    proxy_pass http://employee-django-api:8000;
}
~~~

~~~nginx
# Go frontend ConfigMap
location /api/ {
    proxy_pass http://employee-go-api:8080;
}
~~~

The frontend Dockerfile accepts <code>VITE_API_BASE_URL</code> as a build argument. Vite embeds the environment value into the static application bundle at build time. The exact build command and argument values used for the prebuilt image tags are not stored in a dedicated build script in this repository, so inspect the image/build process before producing replacement tags.

The important architectural point is:

- One maintained frontend source.
- Two frontend build/deployment entries for the two backend targets.
- One backend-specific Nginx upstream per frontend.
- No duplicate frontend feature implementation.

### 2.2 Browser-to-backend request path

Django:

~~~text
Browser
  │
  ▼
http://192.168.122.21:30080
  │
  ▼
employee-django-frontend (Nginx + shared React build)
  │ /api/ reverse proxy
  ▼
employee-django-api Service :8000
  │
  ▼
postgres-primary.databases.svc.cluster.local:5432
  │
  ▼
employee_django database
~~~

Go:

~~~text
Browser
  │
  ▼
http://192.168.122.21:30081
  │
  ▼
employee-go-frontend (Nginx + shared React build)
  │ /api/ reverse proxy
  ▼
employee-go-api Service :8080
  │
  ▼
postgres-primary.databases.svc.cluster.local:5432
  │
  ▼
employee_go database
~~~

When cache mode is enabled, either API may also query Redis Sentinel at:

<code>redis-ha.databases.svc.cluster.local:26379</code>

## 3. Django and Go: same API surface

The Go backend was structured so that the same main API paths can be exercised against it as against Django. The comparison does not require a separate Go frontend or a second k6 route list.

| Method | Endpoint | Django handler area | Go handler area |
|---|---|---|---|
| POST | <code>/api/auth/register</code> | accounts | auth |
| POST | <code>/api/auth/login</code> | accounts | auth |
| POST | <code>/api/auth/refresh</code> | SimpleJWT | auth |
| GET | <code>/api/auth/me</code> | accounts | auth |
| POST | <code>/api/attendance/clock-in</code> | attendance | attendance |
| POST | <code>/api/attendance/clock-out</code> | attendance | attendance |
| GET | <code>/api/attendance/my-history</code> | attendance | attendance |
| POST | <code>/api/leave/request</code> | leave_management | leave |
| GET | <code>/api/leave/my-requests</code> | leave_management | leave |
| POST | <code>/api/leave/cancel/{id}</code> | leave_management | leave |
| GET | <code>/api/admin/dashboard</code> | dashboard | dashboard |
| GET | <code>/api/admin/employees</code> | accounts/admin | employee |
| GET | <code>/api/admin/attendance</code> | attendance/admin | attendance |
| GET | <code>/api/admin/leave-requests</code> | leave_management/admin | leave |
| POST | <code>/api/admin/leave-requests/{id}/review</code> | leave_management/admin | leave |

The health endpoints differ slightly:

- Django: <code>/health/</code>
- Go: <code>/health</code>
- Frontend Nginx: <code>/health</code>, returning a static <code>healthy</code> response.

The Django and Go route registration files are in:

- <code>backend/django/config/urls.py</code> and the per-app URL files.
- <code>backend/go/routes/</code> and <code>backend/go/main.go</code>.

### 3.1 Response contract

Most successful application endpoints return:

~~~json
{
  "success": true,
  "message": "Operation completed.",
  "data": {}
}
~~~

Errors generally return:

~~~json
{
  "success": false,
  "message": "Validation failed.",
  "errors": {
    "field_name": [
      "Description of the validation error."
    ]
  }
}
~~~

List endpoints return a paginated object inside <code>data</code>:

~~~json
{
  "success": true,
  "message": "Records retrieved successfully.",
  "data": {
    "count": 0,
    "next": null,
    "previous": null,
    "results": []
  }
}
~~~

The common page size is 20. Attendance and leave filters use the same main query-parameter names in both backends.

### 3.2 Authentication response difference

The login payload is not fully identical in nesting:

| Value | Django login response | Go login response |
|---|---|---|
| User fields | <code>data.user</code> | Directly in <code>data</code> |
| Access token | <code>data.access</code> | Top-level <code>access</code> |
| Refresh token | <code>data.refresh</code> | Top-level <code>refresh</code> |

The shared frontend's <code>frontend/src/api/auth.ts</code> accepts both layouts. The k6 scripts also branch on the <code>BACKEND</code> environment variable when extracting login tokens.

The refresh response currently exposes <code>access</code> and <code>refresh</code> at the top level. Preserve this behavior or update the frontend and all k6 token-extraction helpers together when modifying authentication.

This is an API compatibility layer, not a claim of identical JSON for every response. Some Go error branches also currently serialize <code>errors.detail</code> as a string rather than an array. Validate error payloads and status codes when changing the Go handlers.

## 4. Business logic parity

The backends implement the same main business rules through different internal code structures.

### 4.1 Authentication and authorization

Django uses DRF permissions and SimpleJWT. Go uses Gin middleware, a custom JWT utility, and repository lookups.

The current common rules are:

- Public users can register and log in.
- Self-service registration creates an employee role.
- Protected endpoints require a valid Bearer access token.
- Administrator endpoints require a user whose role is <code>admin</code>.
- Access tokens are configured for 15 minutes.
- Refresh tokens are configured for 7 days.

Go's password helper implements Django's <code>bcrypt_sha256$</code> hash format. It SHA-256 hashes the password, bcrypt-hashes the hexadecimal digest, and uses the Django-compatible prefix. This allows the Go implementation to verify compatible password hashes in its database.

Go requires <code>JWT_SIGNING_KEY</code> from its environment. The signing key is injected by Kubernetes Secret reference in the Helm values and must never be committed as a literal.

### 4.2 Attendance rules

Both backends provide clock-in, clock-out, personal history, and administrator attendance history.

The expected business behavior is:

- A user can have one active attendance record.
- Clock-in is rejected while an active record already exists.
- Clock-out is rejected if there is no active record.
- Clock-out cannot precede clock-in.
- Personal history is limited to the authenticated employee.
- Administrators can filter attendance by employee and date range.
- Lists are newest-first and paginated.

Django declares a PostgreSQL partial unique constraint for one active record per employee and a check constraint for valid clock-in/clock-out ordering. The Go service performs a lookup before insert; the matching database constraint must also exist in the Go database schema to protect against concurrent clock-in requests. Do not rely solely on a pre-insert lookup for concurrency safety.

### 4.3 Leave rules

Both backends implement:

- Annual, sick, unpaid, and other leave types.
- A valid date range where end date is not earlier than start date.
- No overlapping pending or approved leave requests for the same employee.
- Employee cancellation only while the request is pending.
- Administrator review only while the request is pending.
- Approval rejection when an already approved request overlaps the requested date range.
- Pagination and filtering for employee/admin views.

Both implementations use database transactions and row locks around leave creation/review flows to reduce race conditions. Preserve those transaction boundaries when changing either backend.

### 4.4 Dashboard metrics and cache

Both implementations return the same four dashboard values:

- <code>present_employees</code>
- <code>pending_leave_requests</code>
- <code>total_clock_ins_today</code>
- <code>employees_on_leave_today</code>

When caching is enabled, the API tries Redis first. On a cache miss or Redis error, it queries PostgreSQL. Cache write errors are logged and do not turn a successful database query into a failed dashboard response.

The TTL is 30 seconds. Django uses django-redis with Sentinel discovery; Go uses go-redis's Sentinel failover client. Cache keys have backend-specific suffixes to prevent Django and Go from reading each other's values.

## 5. Data and database boundaries

The backends use separate application databases on the same Patroni-managed PostgreSQL cluster:

| Backend | Database | Role |
|---|---|---|
| Django | <code>employee_django</code> | <code>employee_django</code> |
| Go | <code>employee_go</code> | <code>employee_go</code> |

Both API Deployments use the stable PostgreSQL primary Service. The backend code does not connect to Patroni Pods directly.

Go models map to the Django-compatible table names. For example:

- <code>accounts_user</code>
- <code>attendance_records</code>
- <code>leave_requests</code>

The Go API startup path connects to the database and verifies connectivity. It does not call GORM AutoMigrate in <code>main.go</code>. The <code>cmd/schema-check</code> tool checks whether the expected tables can be queried; it does not create them. Prepare the Go database schema and required constraints before using the Go API.

The two databases should have comparable table definitions and benchmark data if results are to be compared strictly. The k6 runner does not compare row counts or prove that both datasets have the same distribution.

## 6. Helm deployment

The chart is at:

<code>projects/employee-management-benchmark/deployment/helm/employee-management/</code>

It contains one Chart definition and shared templates for the Deployments, Services, and Nginx ConfigMaps.

### 6.1 Four workloads

The checked-in values define:

| Workload | Replicas | Container port | Probe path |
|---|---:|---:|---|
| Django API | 1 | 8000 | <code>/health/</code> |
| Django frontend | 1 | 80 | <code>/health</code> |
| Go API | 1 | 8080 | <code>/health</code> |
| Go frontend | 1 | 80 | <code>/health</code> |

The APIs are ClusterIP Services. The frontends are NodePort Services:

| Frontend | NodePort URL in captured lab |
|---|---|
| Django | <code>http://192.168.122.21:30080</code> |
| Go | <code>http://192.168.122.21:30081</code> |

The chart's <code>values.yaml</code> currently assigns different memory requests and limits to the Django and Go APIs. See the benchmark fairness section below.

### 6.2 Validate rendered resources

From the repository root:

~~~bash
helm lint projects/employee-management-benchmark/deployment/helm/employee-management
helm template employee-management projects/employee-management-benchmark/deployment/helm/employee-management
~~~

Inspect the active cluster:

~~~bash
kubectl get deployments,services -n employee-benchmark -o wide
kubectl get pods -n employee-benchmark -o wide
kubectl get configmaps -n employee-benchmark
kubectl get endpointslices -n employee-benchmark
~~~

The checked-in values file may differ from a previously installed Helm release. Before updating, compare with:

~~~bash
helm list -n employee-benchmark
helm get values -n employee-benchmark employee-management
helm get manifest -n employee-benchmark employee-management
~~~

Do not include Secret contents in documentation or diagnostic output shared publicly.

## 7. k6 benchmark runner

The benchmark runner is:

<code>projects/employee-management-benchmark/benchmarks/benchmark.sh</code>

It requires <code>kubectl</code>, <code>helm</code>, <code>k6</code>, <code>curl</code>, and <code>python3</code>. It checks for the Cilium DaemonSet before a Cilium benchmark and writes results beneath <code>benchmarks/results/cilium/</code>.

### 7.1 Run modes

Run from the benchmark directory:

~~~bash
cd projects/employee-management-benchmark/benchmarks

./benchmark.sh smoke django
./benchmark.sh smoke go
./benchmark.sh load50 both
~~~

The second argument can be <code>django</code>, <code>go</code>, or <code>both</code>. When <code>both</code> is selected, Django is tested first and Go afterwards. They are sequential tests, not simultaneous traffic against both APIs.

The script prompts for the benchmark administrator password for the selected backend(s). Do not put passwords into source files or commit them.

### 7.2 Cache mode

The default is <code>cache-disabled</code>. Select the cache mode through the <code>CACHE</code> environment variable:

~~~bash
CACHE=cache-disabled ./benchmark.sh load50 both
CACHE=cache-enabled ./benchmark.sh load50 both
~~~

For each backend the runner:

1. Sets <code>CACHE_ENABLED</code> on the API Deployment.
2. Waits for the Deployment rollout to complete.
3. Reads the Deployment environment value and confirms it matches the requested mode.
4. Checks the frontend NodePort health endpoint.
5. Executes the selected k6 workload.

For cache-enabled tests, the runner counts Redis HA Pods whose containers are all Ready and requires at least two. This precondition is not a full Sentinel quorum check and does not prove data replication is synchronized.

### 7.3 Test profiles

| Runner mode | k6 workload | User profile | Duration |
|---|---|---|---|
| <code>smoke</code> | read-only | 1 constant VU | 10 seconds |
| <code>baseline</code> | read-only | 5 constant VUs | 60 seconds |
| <code>load20</code> | read-only | 20 constant VUs | 120 seconds |
| <code>load50</code> | read-only | 50 constant VUs | 120 seconds |
| <code>stress</code> | stress | Ramps to 125 VUs | 195 seconds |
| <code>spike</code> | spike | 5 → 100 → 5 VUs | 165 seconds |
| <code>soak</code> | soak | 20 constant VUs | 30 minutes |
| <code>breakpoint</code> | breakpoint | Ramps to 150 VUs | 255 seconds |
| <code>availability</code> | read-only | 1 constant VU | 30 minutes |
| <code>downtime</code> | downtime | 1 VU | 8 minutes |
| <code>all</code> | all above | Depends on profile | Combined |

The runner maps smoke, baseline, load, and availability to <code>k6/read-only.js</code>. Stress, spike, soak, breakpoint, and downtime use their dedicated workload files.

### 7.4 The common read-only workload

The read-only script logs into the selected backend, stores access and refresh tokens for each VU, refreshes tokens before the 15-minute access token expires, then repeatedly issues authenticated GET requests to:

1. <code>/api/admin/dashboard</code>
2. <code>/api/admin/employees</code>
3. <code>/api/attendance/my-history</code>
4. <code>/api/leave/my-requests</code>
5. <code>/api/admin/attendance</code>
6. <code>/api/admin/leave-requests</code>

It validates HTTP 200 and <code>success=true</code> for each call. The configured k6 thresholds are:

- HTTP request failure rate below 1%.
- Check pass rate above 99%.

This is a read-oriented administrator workload. It does not represent a full mix of employee clock-in, clock-out, leave-request writes, and administrator review operations.

The token extraction helper branches on <code>BACKEND</code> because Django and Go login place token values at different levels in the response body.

### 7.5 Downtime/recovery test

The downtime test monitors the frontend URL's <code>/health</code> path and asks for confirmation before restarting only the selected API Deployment.

The frontend Nginx health endpoint returns a static <code>healthy</code> response; it does not test whether the API is responding. During an API restart, the frontend health request can still succeed. The runner therefore measures two distinct things:

- k6 frontend health check results.
- Time from API Deployment restart to the Deployment becoming Available.

The recovery file records whether the restart command worked and the rollout completed. Do not label this as an end-to-end API availability check: the k6 monitor currently does not call an API route during the restart.

For unattended automation the script only permits the auto-approval flag when the mode is downtime:

~~~bash
AUTO_APPROVE_RESTART=true ./benchmark.sh downtime go
~~~

Use interactive confirmation unless the restart is deliberately scheduled and the target is safe to interrupt.

### 7.6 CNI scope

The current benchmark script contains:

~~~bash
CNI="cilium"
~~~

It also verifies that the Cilium DaemonSet exists in <code>kube-system</code>. This runner is therefore Cilium-specific. The historical Calico workload results are retained separately under <code>benchmarks/results/calico/</code> and summarized in <code>benchmarks/reports/calico-benchmark-report.md</code>.

Changing the <code>CNI</code> string alone does not make this script suitable for reproducing Calico results. A valid CNI comparison must verify the active CNI and ensure the run is performed in the intended networking environment.

## 8. Benchmark artifact layout

Each run creates a timestamped directory:

~~~text
benchmarks/results/
└── <cni>/
    └── <backend>/
        └── <cache-mode>/
            └── <test-name>/
                └── <timestamp>/
                    ├── metadata.json
                    ├── pods.txt
                    ├── summary.json
                    ├── run.log
                    └── status.txt
~~~

Downtime tests additionally retain restart output, Pod snapshots after the restart, and a recovery JSON record.

The metadata captures:

- UTC timestamp.
- CNI, backend, and cache mode.
- Test profile, VUs, and duration.
- Git commit.
- Helm release revision.
- API Pod node.
- Frontend base URL.

Retaining the raw summaries and Pod snapshots is important. A benchmark result should be traceable to the code revision, Helm revision, backend, cache mode, and runtime placement.

## 9. Benchmark fairness and current limitations

The current project is suitable for learning and comparative experimentation, but the source configuration shows several factors that prevent a strict language-only performance conclusion.

### 9.1 Resource limits differ

The checked-in Helm values assign:

| API | CPU request | Memory request | CPU limit | Memory limit |
|---|---:|---:|---:|---:|
| Django | 100m | 192Mi | 500m | 512Mi |
| Go | 100m | 128Mi | 500m | 384Mi |

The CPU values match, but the memory requests and limits do not. Equalize them for a more controlled backend comparison.

### 9.2 Database data sets are separate

Django uses <code>employee_django</code> and Go uses <code>employee_go</code>. The runner does not validate row counts, index parity, data distribution, or query-plan equivalence. Check both databases before interpreting differences in latency or throughput.

### 9.3 Connection handling differs

The Django settings use Django's PostgreSQL connection lifetime configuration. The Go database connector sets GORM's SQL pool to a maximum of 20 open connections, 5 idle connections, and a one-hour connection lifetime. These are not automatically equivalent connection budgets.

### 9.4 Each backend has one API Pod

The checked-in values use one replica per API Deployment. Pod placement and node pressure can therefore have a significant impact on the measured result.

### 9.5 Read-only operations dominate

The benchmark scripts mainly call dashboards and list endpoints with an administrator token. They do not load-test all mutating business operations equally. Interpret results as performance under the defined read workload, not as a general ranking of application behavior.

### 9.6 Sequential execution still varies over time

Testing <code>both</code> sequentially avoids direct contention between the backends, but the second run still occurs later. Background cluster workloads, cache temperature, CPU frequency, and resource pressure can vary between runs.

### 9.7 Cache-enabled preconditions are limited

The runner requires two Redis Pods to be Ready, but it does not verify every Sentinel vote, the currently elected master, the replica synchronization state, or the exact cache content before each run.

### 9.8 CNI campaign and observability context

The current script is fixed to Cilium. Historical Calico and current Cilium runs were separate campaigns. Hubble was temporarily disabled during Cilium benchmark execution and enabled again afterwards. Metrics Server was not available for the earlier Calico campaign, so its report does not contain CPU or memory comparisons.

For strict comparison, keep application versions, resource limits, data set, database connection settings, Pod placement, cache configuration, CNI observability, and load generation conditions controlled and recorded.

## 10. Result reporting

The Calico report and CSV are generated from archived raw results:

- <code>benchmarks/reports/calico-benchmark-report.md</code>
- <code>benchmarks/reports/calico-benchmark-results.csv</code>
- <code>benchmarks/generate_calico_report.py</code>

The report keeps failed and inferred outcomes visible. Missing historical status files are not silently treated as passing; where status is inferred from k6 threshold results, the report labels it as inferred.

Cilium raw results are stored under <code>benchmarks/results/cilium/</code>. A matched [Calico and Cilium comparison report](../projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md) and [CSV dataset](../projects/employee-management-benchmark/benchmarks/reports/cni-comparison-results.csv) compare the latest completed run for each of 40 backend/cache/workload combinations. The report keeps failures visible and documents why these separate campaigns do not isolate CNI overhead. Regenerate the report after adding new raw runs with `python3 generate_cni_comparison_report.py` from <code>projects/employee-management-benchmark/benchmarks/</code>.

## 11. Read-only operational checks

~~~bash
# Application Deployments, Pods and Services
kubectl get deployments,services -n employee-benchmark -o wide
kubectl get pods -n employee-benchmark -o wide

# Frontend proxy ConfigMaps
kubectl get configmaps -n employee-benchmark
kubectl get configmap employee-django-nginx -n employee-benchmark -o yaml
kubectl get configmap employee-go-nginx -n employee-benchmark -o yaml

# Workload environment names without exposing Secret values
kubectl describe deployment employee-django-api -n employee-benchmark
kubectl describe deployment employee-go-api -n employee-benchmark

# Backend health through Services (from a temporary diagnostic Pod or API Pod)
kubectl get endpointslices -n employee-benchmark

# Database and cache services
kubectl get pods,services -n databases -o wide
kubectl get pvc -n databases -o wide
~~~

To inspect the effective release configuration:

~~~bash
helm get values -n employee-benchmark employee-management
helm get manifest -n employee-benchmark employee-management
~~~

Review output and remove any sensitive values before sharing.

## 12. Related references

- [Matched Calico/Cilium benchmark comparison](../projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md)
- [WorkSync project README](../projects/employee-management-benchmark/README.md)
- [PostgreSQL HA with Patroni and Redis Sentinel](database-ha-patroni-redis-sentinel.md)
- [Persistent storage with Piraeus, LINSTOR, and DRBD](persistent-storage-piraeus-linstor-drbd.md)
- [Lab architecture](architecture.md)
- [Experiment history](experiments.md)
