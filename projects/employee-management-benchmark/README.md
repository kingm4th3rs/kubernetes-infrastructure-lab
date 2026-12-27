# WorkSync Employee Management Benchmark

WorkSync is an employee attendance and leave-management application built to compare two backend implementations behind one shared React frontend:

- **Django:** Python, Django REST Framework, and SimpleJWT.
- **Go:** Go, Gin, GORM, and a custom JWT implementation.

Both backends implement the same core employee and administrator workflows and expose the same main API route set. The purpose is to compare the backends under the same application-facing workload, with the same frontend, PostgreSQL platform, Redis cache service, Kubernetes cluster, and k6 test suite.

This is a learning and benchmarking project, not a production-ready HR or timekeeping product.

> **Runtime reference:** Kubernetes and application details in the infrastructure documentation are based on the captured environment on 22 December 2026. Check the live Helm release and cluster before relying on image tags, Pod placement, or runtime settings.

> **Deploying WorkSync?** Start with the repository [Quick Start](../../QUICKSTART.md) for the image build, Secret setup, PostgreSQL preparation, schema migrations, Helm installation, and verification sequence.

## 1. What the application does

WorkSync provides two role-based experiences.

### Employee

- Register an employee account.
- Sign in and view the employee dashboard.
- Clock in and clock out.
- Review personal attendance history.
- Submit leave requests.
- View personal leave requests.
- Cancel a leave request while it is still pending.
- View personal profile information.

### Administrator

- Sign in with an administrator account.
- View dashboard metrics.
- List employees.
- Review attendance records with filters.
- Review leave requests.
- Approve or reject pending leave requests and include an administrator comment.
- View administrator profile information.

The employee and administrator pages are implemented once in the shared frontend. The backend decides whether the authenticated user is allowed to perform an operation.

## 2. One frontend, two backends

There is one frontend source tree:

<code>frontend/</code>

It contains the React pages, route definitions, API client, authentication context, and typed API helpers. There is no separate Django frontend source tree and Go frontend source tree.

The same UI is deployed twice in Kubernetes so each browser entry point can be routed to a different API implementation:

~~~text
                         Shared React / TypeScript source
                                  frontend/
                                      │
                          ┌───────────┴───────────┐
                          │                       │
                    Frontend build A        Frontend build B
                          │                       │
                 Django frontend Pod      Go frontend Pod
                 NodePort 30080            NodePort 30081
                          │                       │
                    Nginx proxy             Nginx proxy
                          │                       │
                 employee-django-api       employee-go-api
                     Service                   Service
                          │                       │
                      Django API                 Go API
                          │                       │
                 employee_django DB        employee_go DB
                          │                       │
                   postgres-primary Service (shared)
~~~

The two frontend Deployments use the same frontend code, but the checked-in Helm values refer to two frontend image names:

- <code>employee-django-frontend:1.0.1</code>
- <code>employee-go-frontend:1.0.1</code>

They also mount different Nginx ConfigMaps:

- <code>employee-django-nginx</code> proxies <code>/api/</code> to <code>employee-django-api:8000</code>.
- <code>employee-go-nginx</code> proxies <code>/api/</code> to <code>employee-go-api:8080</code>.

This is a shared frontend implementation with two backend-specific deployment configurations. It avoids maintaining duplicate page components and user-interface logic.

### Frontend API base URL

The frontend reads <code>VITE_API_BASE_URL</code> from the Vite environment. The value is compiled into the static JavaScript bundle at image-build time; it is not a normal runtime container environment variable that can automatically rewrite an already-built bundle.

The example file <code>frontend/.env.example</code> currently uses:

~~~env
VITE_API_BASE_URL=http://localhost:8000
~~~

For local development, set this value to the API address being tested. In Kubernetes, the intended request path is through the frontend's same-origin Nginx <code>/api/</code> reverse proxy. Make sure the value compiled into each frontend image sends requests through the matching frontend origin so the correct Nginx ConfigMap can forward them.

The Dockerfile accepts a build argument named <code>VITE_API_BASE_URL</code>. The repository contains the image references and Nginx proxy ConfigMaps, but it does not contain a complete automated image-build script recording the exact build argument used for each prebuilt frontend image. Verify the built bundle and image configuration when rebuilding.

## 3. Backend implementations

The backends are designed to provide equivalent business workflows. They are not the same implementation internally: each uses the idioms and libraries of its language.

### Django backend

The Django backend is located at <code>backend/django/</code>.

| Layer | Main responsibility |
|---|---|
| Django models | Users, attendance records, and leave requests |
| Serializers | Validate input and shape API responses |
| Views | Handle HTTP operations and business workflows |
| URL configuration | Register API paths |
| DRF permissions | Enforce authenticated and administrator access |
| SimpleJWT | Issue and refresh access tokens |
| Django ORM | Query PostgreSQL |
| django-redis | Cache dashboard metrics through Redis Sentinel |

Django REST Framework provides request parsing, serializers, pagination, authentication integration, and HTTP responses. The custom exception handler converts framework exceptions into the project's error-envelope format.

The registered Django applications are:

- <code>accounts</code>
- <code>attendance</code>
- <code>leave_management</code>
- <code>dashboard</code>

### Go backend

The Go backend is located at <code>backend/go/</code>.

| Layer | Main responsibility |
|---|---|
| <code>routes/</code> | Register Gin routes and middleware |
| <code>middleware/</code> | Validate access tokens and enforce administrator role |
| <code>handlers/</code> | Parse HTTP requests and write JSON responses |
| <code>services/</code> | Apply business rules |
| <code>repositories/</code> | Run PostgreSQL queries through GORM |
| <code>models/</code> | Map Go structs to the PostgreSQL tables |
| <code>utils/</code> | JWT and password-hash helpers |
| <code>database/</code> | Configure and validate PostgreSQL connections |

The Go implementation separates route registration, HTTP handling, business logic, and database access. This makes it possible to compare a Django/DRF implementation with a Gin/GORM implementation without changing the main application workflows.

### Shared PostgreSQL platform, separate databases

Both APIs connect to the Patroni-managed PostgreSQL primary Service:

<code>postgres-primary.databases.svc.cluster.local:5432</code>

They use separate databases and credentials:

| Backend | Database | Role |
|---|---|---|
| Django | <code>employee_django</code> | <code>employee_django</code> |
| Go | <code>employee_go</code> | <code>employee_go</code> |

This keeps the two datasets separate while using the same PostgreSQL HA platform. The applications do not connect directly to Patroni Pods or LINSTOR volumes.

The Go GORM models explicitly map to the Django-style table names used by the application schema, including <code>accounts_user</code>, <code>attendance_records</code>, and <code>leave_requests</code>. The Go server does not run an automatic schema migration in <code>main.go</code>. The separate <code>cmd/schema-check</code> utility verifies that the expected tables can be queried; it does not create or migrate the schema. Provision the Go database schema before starting the Go API.

## 4. API compatibility: Go routes aligned with Django

The Go backend was developed to expose the same main route paths and HTTP methods as Django so the same frontend and k6 scenarios can exercise either backend.

The table below describes the application endpoints in both implementations. The health endpoints are the exception in their trailing-slash convention.

| Method | API path | Access | Function |
|---|---|---|---|
| GET | <code>/health/</code> Django; <code>/health</code> Go | Public | Backend health |
| POST | <code>/api/auth/register</code> | Public | Register an employee |
| POST | <code>/api/auth/login</code> | Public | Authenticate and issue tokens |
| POST | <code>/api/auth/refresh</code> | Public | Refresh JWT tokens |
| GET | <code>/api/auth/me</code> | Authenticated | Get current user |
| POST | <code>/api/attendance/clock-in</code> | Employee | Create active attendance record |
| POST | <code>/api/attendance/clock-out</code> | Employee | Close active attendance record |
| GET | <code>/api/attendance/my-history</code> | Employee | Get personal attendance history |
| POST | <code>/api/leave/request</code> | Employee | Submit a leave request |
| GET | <code>/api/leave/my-requests</code> | Employee | List personal leave requests |
| POST | <code>/api/leave/cancel/:id</code> | Employee | Cancel a pending request |
| GET | <code>/api/admin/dashboard</code> | Admin | Read dashboard metrics |
| GET | <code>/api/admin/employees</code> | Admin | List employees |
| GET | <code>/api/admin/attendance</code> | Admin | List/filter attendance |
| GET | <code>/api/admin/leave-requests</code> | Admin | List/filter leave requests |
| POST | <code>/api/admin/leave-requests/:id/review</code> | Admin | Approve or reject a leave request |

The Django URL patterns use <code>&lt;int:pk&gt;</code> for path parameters; Gin uses <code>:id</code>. These are framework-specific route-parameter syntaxes for the same URL structure.

### Query parameters and pagination

Both backends expose the same main filter and pagination inputs:

| Endpoint | Query parameters |
|---|---|
| Personal attendance | <code>start_date</code>, <code>end_date</code>, <code>page</code> |
| Admin attendance | <code>employee_id</code>, <code>start_date</code>, <code>end_date</code>, <code>page</code> |
| Admin leave requests | <code>status</code>, <code>employee_id</code>, <code>start_date</code>, <code>end_date</code>, <code>page</code> |
| Employee list | <code>page</code> |

The page size is 20 records. List responses use:

~~~json
{
  "count": 0,
  "next": null,
  "previous": null,
  "results": []
}
~~~

### Response envelope

Successful responses generally use the common envelope:

~~~json
{
  "success": true,
  "message": "Operation completed.",
  "data": {}
}
~~~

Validation and application errors generally use:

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

The main API paths, operation meanings, successful resource shapes, filters, and pagination were aligned so the frontend and the benchmark workload can call the same endpoint names.

This does not mean every edge-case response is byte-for-byte identical. In particular, some Go error branches currently return <code>errors.detail</code> as a string while other branches and Django return a list. Error text and some HTTP status choices should be compared when expanding the compatibility tests.

### Login token response shape

There is one deliberate response-shape difference the frontend and k6 scripts currently account for:

- Django login returns <code>data.user</code>, <code>data.access</code>, and <code>data.refresh</code>.
- Go login returns user fields inside <code>data</code>, and <code>access</code>/<code>refresh</code> at the top level.

The shared frontend's <code>frontend/src/api/auth.ts</code> accepts both structures. The k6 workloads use the <code>BACKEND</code> variable to extract the appropriate token fields.

The refresh endpoint returns token fields at the top level in both current implementations. Keep this difference in mind when changing authentication handlers or the k6 login helper.

## 5. Business logic implemented in both backends

### Authentication and roles

- Users log in with email and password.
- New self-service registrations receive the employee role.
- Authenticated API calls use Bearer access tokens.
- Administrator endpoints require an authenticated user with the admin role.
- Access tokens last 15 minutes; refresh tokens last 7 days in the checked-in configurations.

The Go password utility implements Django's <code>bcrypt_sha256$</code> storage format: it SHA-256 hashes the raw password, bcrypt-hashes the resulting hex value, and adds the Django-compatible prefix. This allows Go to verify password hashes stored in the compatible PostgreSQL user table.

Go requires <code>JWT_SIGNING_KEY</code> to be supplied through its environment/Secret. Do not commit that value or any other application credential.

### Attendance

- Clock-in creates an attendance row with a clock-in timestamp and no clock-out timestamp.
- A second active clock-in is rejected.
- Clock-out requires an active record.
- Personal history is ordered newest first and supports date filters and pagination.
- Administrators can filter all attendance by employee and date range.

The Django model declares a partial unique constraint for one active attendance row per employee, and a check constraint preventing clock-out earlier than clock-in. The Go service performs an active-record lookup before creating a row. Its safe concurrent behavior depends on the matching database constraints being present in the Go database schema; do not treat the preliminary application lookup as a substitute for a database uniqueness constraint.

### Leave management

- Employees can submit annual, sick, unpaid, or other leave requests.
- End date cannot precede start date.
- New requests cannot overlap an existing pending or approved leave request for the same employee.
- Employees can cancel only pending requests.
- Administrators can approve or reject only pending requests.
- Approved leave cannot overlap another approved request for the same employee.
- Leave lists support filters and pagination.

Both codebases use database transactions and row locking around important leave-request operations to reduce race conditions between concurrent submissions and reviews.

### Administrator dashboard

Both dashboards return four metrics:

- <code>present_employees</code>
- <code>pending_leave_requests</code>
- <code>total_clock_ins_today</code>
- <code>employees_on_leave_today</code>

When caching is enabled, Django uses django-redis with Sentinel discovery and Go uses go-redis with Sentinel failover options. Both cache dashboard metrics for 30 seconds and fall back to PostgreSQL if a cache lookup or write fails.

The cache keys intentionally use separate backend suffixes (<code>django</code> and <code>go</code>) to prevent one implementation from serving the other's cached dashboard result.

## 6. Frontend behavior

The frontend is built with React, TypeScript, Vite, React Router, and Axios.

The route tree includes:

| Browser path | Role |
|---|---|
| <code>/login</code> | Public |
| <code>/register</code> | Public |
| <code>/dashboard</code> | Employee |
| <code>/attendance</code> | Employee |
| <code>/leave</code> | Employee |
| <code>/profile</code> | Employee |
| <code>/admin</code> | Admin |
| <code>/admin/profile</code> | Admin |
| <code>/admin/leave-requests</code> | Admin |
| <code>/admin/employees</code> | Admin |
| <code>/admin/attendance</code> | Admin |

The <code>AuthContext</code> restores the current user, holds the authenticated user state, and exposes login/logout methods. <code>ProtectedRoute</code> guards the employee and administrator page groups by role.

The Axios API client:

1. Reads the access token from browser local storage and sends it as a Bearer token.
2. Detects HTTP 401 responses.
3. Refreshes the access token using the stored refresh token.
4. Shares a single in-progress refresh request between concurrent failed requests.
5. Retries the original request after a successful refresh.
6. Clears the stored session and dispatches a session-expired event if refresh fails.

The UI uses the same API path names irrespective of whether the selected frontend image is routed to Django or Go.

## 7. Kubernetes deployment

The Helm chart is located at:

<code>deployment/helm/employee-management/</code>

The chart uses shared templates for Deployments and Services. Its values define four workloads:

| Deployment | Container port | Kubernetes Service | Exposure |
|---|---:|---|---|
| <code>employee-django-api</code> | 8000 | <code>employee-django-api</code> | ClusterIP |
| <code>employee-django-frontend</code> | 80 | <code>employee-django-frontend</code> | NodePort 30080 |
| <code>employee-go-api</code> | 8080 | <code>employee-go-api</code> | ClusterIP |
| <code>employee-go-frontend</code> | 80 | <code>employee-go-frontend</code> | NodePort 30081 |

The API Services are internal to Kubernetes. Users and k6 reach the frontend NodePorts, and Nginx forwards the API paths to the selected backend.

### Application request paths

Django:

~~~text
Browser
  -> Worker NodePort 30080
  -> Shared React frontend assets in Nginx
  -> /api/ reverse proxy
  -> employee-django-api Service :8000
  -> postgres-primary Service :5432
  -> employee_django database
~~~

Go:

~~~text
Browser
  -> Worker NodePort 30081
  -> Shared React frontend assets in Nginx
  -> /api/ reverse proxy
  -> employee-go-api Service :8080
  -> postgres-primary Service :5432
  -> employee_go database
~~~

When cache mode is enabled, each API additionally connects to Redis Sentinel at:

<code>redis-ha.databases.svc.cluster.local:26379</code>

### Resource requests and limits

The checked-in chart values currently use different API resource allocations:

| API | CPU request | Memory request | CPU limit | Memory limit |
|---|---:|---:|---:|---:|
| Django | 100m | 192Mi | 500m | 512Mi |
| Go | 100m | 128Mi | 500m | 384Mi |

The chart sets one replica for each API and each frontend in the captured values. The Pods are not resource-identical. This is an important benchmark caveat: a direct latency/throughput comparison is not a perfectly isolated language/runtime comparison while memory requests and limits differ.

### Inspect or validate the chart

From the repository root:

~~~bash
helm lint projects/employee-management-benchmark/deployment/helm/employee-management
helm template employee-management projects/employee-management-benchmark/deployment/helm/employee-management
~~~

Inspect live resources:

~~~bash
kubectl get deployments,services -n employee-benchmark -o wide
kubectl get pods -n employee-benchmark -o wide
kubectl get configmaps -n employee-benchmark
kubectl get endpointslices -n employee-benchmark
~~~

Do not assume the checked-in values file is the exact installed release configuration; compare it with <code>helm get values</code> and the rendered manifests.

## 8. Run the application locally

The frontend is a Vite application. Its dependencies are declared in <code>frontend/package.json</code>.

~~~bash
cd projects/employee-management-benchmark/frontend
cp .env.example .env
npm ci
npm run dev
~~~

The example <code>.env</code> points to <code>http://localhost:8000</code>. Change <code>VITE_API_BASE_URL</code> to the address/port of the backend being tested. Vite reads this value when the development server/build starts.

To create a production frontend build:

~~~bash
npm run lint
npm run build
~~~

The frontend Dockerfile also accepts <code>VITE_API_BASE_URL</code> as a Docker build argument and packages the generated static files into Nginx.

Backend local execution requires a reachable PostgreSQL database and the corresponding environment variables. Go additionally requires <code>JWT_SIGNING_KEY</code>. Cache-enabled runs require the Redis Sentinel address and password. Do not put real credentials in tracked files.

The repository currently does not provide one top-level Compose file or a complete one-command local-stack launcher. Use the Dockerfiles, backend environment settings, and Helm values as the configuration references.

## 9. Benchmarking with k6

The benchmark runner is:

<code>benchmarks/benchmark.sh</code>

It runs the same main k6 read workload against either backend through the respective frontend NodePort.

### Basic usage

Run from the repository root:

~~~bash
cd projects/employee-management-benchmark/benchmarks

# One backend
./benchmark.sh smoke django
./benchmark.sh smoke go

# Both backends; the runner executes them one after the other
./benchmark.sh load50 both
~~~

The script prompts for the benchmark administrator password for each selected backend. It does not require putting the password directly in the command line.

### Cache mode

The default is cache-disabled. Set <code>CACHE</code> to switch the selected API Deployment before the test:

~~~bash
# Cache disabled
CACHE=cache-disabled ./benchmark.sh load50 both

# Cache enabled
CACHE=cache-enabled ./benchmark.sh load50 both
~~~

The runner changes <code>CACHE_ENABLED</code> in each selected API Deployment, waits for the rollout, and verifies the resulting environment setting.

For cache-enabled tests, it also checks that at least two Redis HA Pods have all containers Ready. This is a simple availability precondition, not a complete Sentinel quorum or replica synchronization check.

### Test profiles

| Runner mode | Workload | Virtual users | Duration / stages |
|---|---|---:|---|
| <code>smoke</code> | Read-only | 1 | 10 seconds |
| <code>baseline</code> | Read-only | 5 | 60 seconds |
| <code>load20</code> | Read-only | 20 | 120 seconds |
| <code>load50</code> | Read-only | 50 | 120 seconds |
| <code>stress</code> | Ramping stress | 10 → 125 | 195 seconds total |
| <code>spike</code> | Ramping spike | 5 → 100 → 5 | 165 seconds total |
| <code>soak</code> | Constant load | 20 | 30 minutes |
| <code>breakpoint</code> | Ramping breakpoint | 10 → 150 | 255 seconds total |
| <code>availability</code> | Read-only | 1 | 30 minutes |
| <code>downtime</code> | Frontend health monitor + API restart | 1 | 8 minutes |
| <code>all</code> | Runs all profiles above | Varies | Combined run |

The read-only workload logs in, refreshes tokens before the 15-minute access-token lifetime is reached, and repeatedly calls:

- <code>/api/admin/dashboard</code>
- <code>/api/admin/employees</code>
- <code>/api/attendance/my-history</code>
- <code>/api/leave/my-requests</code>
- <code>/api/admin/attendance</code>
- <code>/api/admin/leave-requests</code>

Each response is checked for HTTP 200 and <code>success=true</code>. The common k6 thresholds require an HTTP failure rate below 1% and a check pass rate above 99%.

### Backend target and sequential execution

The runner supports <code>django</code>, <code>go</code>, or <code>both</code>. With <code>both</code>, it runs the Django set first and the Go set second. It does not generate simultaneous load against both APIs.

This avoids the two backends competing with each other during a single test window. It does not remove time-of-day effects, background cluster activity, database dataset differences, or Pod resource-allocation differences.

### Downtime and recovery test

The downtime test:

1. Starts k6 against the selected frontend NodePort health endpoint.
2. Waits 30 seconds.
3. Requires explicit confirmation before restarting the selected API Deployment.
4. Measures time from the API restart command to the Deployment becoming Available.
5. Saves before/after Pod inventory, the k6 output, and a recovery record.

The monitored <code>/health</code> endpoint belongs to the frontend Nginx container and returns a static healthy response. It does not proxy to the API. Therefore, frontend health checks can remain successful while the API is restarting. The separate Deployment rollout measurement is the API recovery indicator. Do not interpret this scenario as an end-to-end API request availability test.

Automatic approval is restricted by the script to downtime mode:

~~~bash
AUTO_APPROVE_RESTART=true ./benchmark.sh downtime go
~~~

Use the interactive confirmation by default. Only use automatic approval when the restart is intentional and the target environment is safe to interrupt.

### CNI scope

The current <code>benchmark.sh</code> script sets <code>CNI=cilium</code> and checks that the Cilium DaemonSet exists in <code>kube-system</code>. Its current purpose is to run the Cilium campaign and write to <code>results/cilium/</code>.

The earlier Calico results are archived separately under <code>results/calico/</code>, with a generated report in <code>reports/calico-benchmark-report.md</code>. Do not change only the CNI label in the current script and assume that this recreates a valid Calico benchmark environment.

### Benchmark artifacts

Each run stores artifacts under:

~~~text
benchmarks/results/<cni>/<backend>/<cache-mode>/<test>/<timestamp>/
~~~

Depending on the test, the directory contains:

- <code>metadata.json</code> — timestamp, CNI, backend, cache mode, test, VUs, duration, Git commit, Helm revision, node, and frontend URL.
- <code>pods.txt</code> — Pod snapshot from the run.
- <code>summary.json</code> — k6 summary metrics.
- <code>run.log</code> — test output.
- <code>status.txt</code> — pass/fail/cancelled status.
- Downtime-specific restart and recovery files.

Raw run artifacts are retained so the report can be checked against the underlying evidence.

## 10. Benchmark interpretation and fairness limits

The project makes the request paths and main workflows comparable, but the current environment is not a perfectly controlled language-only benchmark.

Account for these limits when interpreting results:

1. **Different API resource limits.** Django and Go have different memory requests and limits in the committed Helm values.
2. **Different databases.** The backends use separate PostgreSQL databases. Their row counts and data distributions must be checked before a strict performance comparison; the benchmark runner does not verify dataset equivalence.
3. **Different connection-pool behavior.** Django and Go use different database connection-management settings.
4. **Single API replica.** Each API Deployment is configured with one replica, and load is not distributed across multiple API Pods.
5. **Sequential test windows.** Running <code>both</code> sequentially avoids direct contention but introduces possible time-related variation.
6. **Read-oriented workload.** The common k6 workload repeatedly exercises authenticated dashboard and list endpoints. It does not represent a balanced mix of employee clock-in, clock-out, leave submissions, or administrator writes.
7. **Cache precondition is basic.** Two Redis Pods being Ready does not prove Sentinel quorum, current master/replica health, or identical cache contents.
8. **Frontend health is not API health.** The downtime monitor checks the Nginx frontend endpoint and separately times API Deployment rollout.
9. **CNI script is Cilium-specific.** Calico results are archived from a previous run campaign.
10. **Resource metrics were unavailable for the Calico campaign.** The historical Calico report does not include CPU/memory comparisons.

For a tighter benchmark, equalize API resource requests/limits, database connection budgets, dataset sizes, Pod placement, cache state, test start conditions, and observability settings. Record the actual runtime state with every run rather than relying only on checked-in values.

## 11. Results currently retained in the repository

The Calico-only report is generated from the archived k6 summaries, metadata, status, and recovery files:

<code>benchmarks/reports/calico-benchmark-report.md</code>

The report records separate outcomes for Django and Go under cache-enabled and cache-disabled modes. It includes failures and notes where old cache-disabled status files were missing and the final status was inferred from k6 thresholds.

Cilium runs are retained as raw artifacts below <code>benchmarks/results/cilium/</code>. The matched [Calico and Cilium comparison report](benchmarks/reports/cni-comparison-report.md) now compares 40 backend/cache/workload combinations, selecting the latest completed Cilium run for each combination. The [comparison CSV](benchmarks/reports/cni-comparison-results.csv) contains the per-case metrics. The report is descriptive rather than causal because the campaigns used different application commits, dates, Helm revisions, and other runtime conditions. It does not claim that the CNI alone caused the observed differences.

Regenerate the comparison after adding new run artifacts with:

~~~bash
cd projects/employee-management-benchmark/benchmarks
python3 generate_cni_comparison_report.py
~~~

## 12. Project layout

~~~text
employee-management-benchmark/
├── README.md
├── frontend/
│   ├── src/
│   │   ├── api/             # Shared API client and typed endpoint helpers
│   │   ├── context/         # Authentication state
│   │   ├── components/      # Protected routes and common UI
│   │   └── pages/           # Employee and administrator pages
│   ├── Dockerfile
│   └── nginx.conf
├── backend/
│   ├── django/
│   │   ├── accounts/
│   │   ├── attendance/
│   │   ├── leave_management/
│   │   └── dashboard/
│   └── go/
│       ├── routes/
│       ├── middleware/
│       ├── handlers/
│       ├── services/
│       ├── repositories/
│       ├── models/
│       ├── database/
│       └── utils/
├── deployment/
│   └── helm/employee-management/
└── benchmarks/
    ├── benchmark.sh
    ├── k6/
    ├── results/
    │   ├── calico/
    │   └── cilium/
    └── reports/
~~~

## 13. Security and operational notes

- Do not commit real passwords, Django secret keys, JWT signing keys, Redis passwords, or populated Kubernetes Secret objects.
- Use Kubernetes Secrets for application credentials.
- The Go backend must receive <code>JWT_SIGNING_KEY</code> or it cannot create/validate tokens.
- The database application roles should not be PostgreSQL superusers.
- The frontend stores JWTs in browser local storage in the current implementation. This is a project design choice and should be revisited for a production threat model.
- The benchmark script restarts an API Deployment only in the downtime test and requires confirmation unless the explicit downtime-only auto-approval flag is set.
- Redis is a cache, not the source of truth for application records.
- A passing k6 threshold does not prove correctness of every employee workflow or prove database failover.

## 14. Related infrastructure documentation

- [Matched Calico/Cilium benchmark comparison](benchmarks/reports/cni-comparison-report.md)
- [Lab architecture](../../docs/architecture.md)
- [PostgreSQL HA with Patroni and Redis Sentinel](../../docs/database-ha-patroni-redis-sentinel.md)
- [Persistent storage with Piraeus, LINSTOR, and DRBD](../../docs/persistent-storage-piraeus-linstor-drbd.md)
- [Experiment history](../../docs/experiments.md)

