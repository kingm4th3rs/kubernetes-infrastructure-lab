# Quick Start

This guide is the entry point for deploying **WorkSync**, the employee-management application, into a Kubernetes cluster that already has the required data services.

> **Scope:** this is an application deployment quick start, not a host or Kubernetes rebuild. For an Omarchy host and a fresh Cilium-first cluster, use [REBUILD.md](REBUILD.md). Read [Fresh-cluster and configuration warnings](#12-fresh-cluster-and-configuration-warnings) before using this application guide with a new cluster.

## 1. What you will deploy

WorkSync has one React/TypeScript frontend source and two API implementations:

- Django REST Framework / Python.
- Go / Gin.

The Helm chart creates four workloads and four Services:

| Workload | Service type | Port |
|---|---|---:|
| Django API | ClusterIP | 8000 |
| Django frontend | NodePort | 30080 |
| Go API | ClusterIP | 8080 |
| Go frontend | NodePort | 30081 |

Each frontend uses an Nginx ConfigMap to proxy `/api/` to its matching API Service. PostgreSQL is the source of truth. Redis Sentinel is used for the optional dashboard cache; the committed Helm values currently enable it.

## 2. Prerequisites

The commands below assume:

- A working Kubernetes cluster and a working `kubectl` context.
- Helm 4 (the Omarchy host bootstrap installs the current Arch package), Podman, and access to a container registry that the Kubernetes nodes can pull from.
- A running PostgreSQL/Patroni service named `postgres-primary` in namespace `databases`.
- The two PostgreSQL databases and roles described in [Database preparation](#5-prepare-postgresql).
- A working Redis Sentinel service at `redis-ha.databases.svc.cluster.local:26379`, with master set `mymaster`.
- The Redis password already configured for that Redis release.
- Permission to create namespaces, Secrets, Deployments, Services, and Jobs.

For the captured lab topology, the worker addresses are `192.168.122.21` and `192.168.122.22`. Replace them with addresses reachable from your browser.

### Preflight checks

Run these before changing anything:

~~~bash
kubectl config current-context
kubectl get nodes -o wide
kubectl get storageclass
kubectl get pods -n databases -o wide
kubectl get svc,endpointslices -n databases
~~~

Confirm that PostgreSQL and Redis have ready endpoints:

~~~bash
kubectl get endpointslices -n databases
kubectl get pods -n databases
~~~

The following should exist and have ready endpoints:

- `postgres-primary` on port `5432`.
- `redis-ha` / Sentinel on port `26379`.

If either dependency is missing or unhealthy, stop here and use the database and storage guides before deploying WorkSync. A Pod being `Running` is not, by itself, proof that the database or Sentinel service is usable.

## 3. Build and publish the application images

The chart currently contains placeholder-style image references under `docker.io/library/`. Replace them with images in a registry accessible to every Kubernetes worker.

Set your registry namespace (example: GitHub Container Registry):

~~~bash
export REGISTRY="ghcr.io/YOUR-LOWERCASE-GITHUB-OWNER"
~~~

Authenticate to the registry using your normal registry credentials. On the Omarchy host, use the rootful Podman context consistently for login, build, and push. Do not put a token in this document or in the repository:

~~~bash
sudo podman login ghcr.io
~~~

Build and push the four images from their respective build contexts:

~~~bash
# Django API
sudo podman build --platform linux/amd64 \
  -t "${REGISTRY}/employee-django:1.0.1" \
  projects/employee-management-benchmark/backend/django
sudo podman push "${REGISTRY}/employee-django:1.0.1"

# Go API
sudo podman build --platform linux/amd64 \
  -t "${REGISTRY}/employee-go:1.0.1" \
  projects/employee-management-benchmark/backend/go
sudo podman push "${REGISTRY}/employee-go:1.0.1"

# Shared React frontend, built with a same-origin API base URL.
# The Helm Nginx ConfigMaps route /api/ to the matching backend Service.
sudo podman build --platform linux/amd64 \
  --build-arg VITE_API_BASE_URL=/ \
  -t "${REGISTRY}/employee-django-frontend:1.0.1" \
  projects/employee-management-benchmark/frontend
sudo podman push "${REGISTRY}/employee-django-frontend:1.0.1"

sudo podman build --platform linux/amd64 \
  --build-arg VITE_API_BASE_URL=/ \
  -t "${REGISTRY}/employee-go-frontend:1.0.1" \
  projects/employee-management-benchmark/frontend
sudo podman push "${REGISTRY}/employee-go-frontend:1.0.1"
sudo podman push "${REGISTRY}/employee-django-frontend:1.0.1"
~~~

The two frontend images use the same source and build configuration; separate image names are used because the chart deploys two independent frontend entry points.

**Important frontend setting:** `VITE_API_BASE_URL` is compiled into the static bundle at build time. For these Kubernetes frontends, use `/` so browser requests stay on the frontend origin and reach the chart's `/api/` Nginx proxy. The tracked `frontend/.env.example` points to `http://localhost:8000` for local development; do not use that default for the Kubernetes frontend images.

Make sure the images are public or that the cluster already has credentials to pull from your private registry. The chart currently does not define an `imagePullSecrets` field.

## 4. Create the application namespace and Secrets

The Helm chart reads these Secret references from the `employee-benchmark` namespace:

| Secret | Required keys | Used by |
|---|---|---|
| `employee-django-credentials` | `DB_PASSWORD`, `DJANGO_SECRET_KEY` | Django API |
| `employee-go-credentials` | `DB_PASSWORD`, `JWT_SIGNING_KEY` | Go API |
| `redis-credentials` | `REDIS_PASSWORD` | Both APIs |

Create the namespace:

~~~bash
kubectl create namespace employee-benchmark \
  --dry-run=client -o yaml | kubectl apply -f -
~~~

The Redis chart in the `databases` namespace uses a different Secret key name: `redis-password`. The application Secret below is a separate namespaced object, and its password must match the password already configured in Redis. **Do not rotate or replace the existing Redis Secret as part of this step.**

The following Bash block prompts for database and Redis passwords without echoing them, generates the Django/JWT signing keys locally, and applies only the application Secrets. Enter the same DB passwords that are assigned to the PostgreSQL roles in the next section, and the current Redis password:

~~~bash
bash <<'BASH'
set -euo pipefail
set +x

read -r -s -p "Password for PostgreSQL role employee_django: " DJANGO_DB_PASSWORD
printf '\n'
read -r -s -p "Password for PostgreSQL role employee_go: " GO_DB_PASSWORD
printf '\n'
read -r -s -p "Existing Redis password: " REDIS_PASSWORD
printf '\n'

DJANGO_SECRET_KEY="$(python3 -c 'import secrets; print(secrets.token_urlsafe(50))')"
JWT_SIGNING_KEY="$(openssl rand -hex 32)"

kubectl create secret generic employee-django-credentials \
  --namespace employee-benchmark \
  --from-literal=DB_PASSWORD="$DJANGO_DB_PASSWORD" \
  --from-literal=DJANGO_SECRET_KEY="$DJANGO_SECRET_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic employee-go-credentials \
  --namespace employee-benchmark \
  --from-literal=DB_PASSWORD="$GO_DB_PASSWORD" \
  --from-literal=JWT_SIGNING_KEY="$JWT_SIGNING_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic redis-credentials \
  --namespace employee-benchmark \
  --from-literal=REDIS_PASSWORD="$REDIS_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

unset DJANGO_DB_PASSWORD GO_DB_PASSWORD REDIS_PASSWORD
unset DJANGO_SECRET_KEY JWT_SIGNING_KEY
BASH
~~~

These commands do not print Secret values. Kubernetes Secrets are base64-encoded by default, not encrypted merely because they are Secrets; configure encryption at rest and appropriate RBAC for a real environment.

## 5. Prepare PostgreSQL

WorkSync expects two databases and two least-privilege application roles:

| Backend | Database | Role |
|---|---|---|
| Django | `employee_django` | `employee_django` |
| Go | `employee_go` | `employee_go` |

If they already exist, verify the database names, role names, and passwords instead of recreating them.

For a new lab database, start a temporary PostgreSQL client inside the `databases` namespace. The command prompts for the PostgreSQL administrative password:

~~~bash
kubectl run -it --rm pg-client \
  --namespace databases \
  --image=postgres:18 \
  --restart=Never \
  -- psql -h postgres-primary.databases.svc.cluster.local \
       -p 5432 -U postgres -d postgres -W
~~~

At the `psql` prompt, inspect existing roles and databases:

~~~sql
SELECT rolname FROM pg_roles
WHERE rolname IN ('employee_django', 'employee_go');

SELECT datname FROM pg_database
WHERE datname IN ('employee_django', 'employee_go');
~~~

Create only the objects that are missing. For each new role, use `\password` so PostgreSQL prompts for the password rather than requiring it in SQL or shell history:

~~~sql
CREATE ROLE employee_django LOGIN;
\password employee_django
CREATE DATABASE employee_django OWNER employee_django;

CREATE ROLE employee_go LOGIN;
\password employee_go
CREATE DATABASE employee_go OWNER employee_go;
~~~

The passwords entered here must match the values entered when creating the application Secrets. If a role or database already exists, do not run its `CREATE` statement again. Review ownership and permissions before proceeding.

### Schema initialization

The Django backend has checked-in Django migrations. The Go models use the same Django-style table names, but the Go server does **not** run GORM AutoMigrate and the repository does not currently contain a separate Go SQL migration set. Run the schema initialization only after deploying the application images; the exact steps are in [Run database migrations](#7-wait-for-workloads-and-run-database-migrations).


## 6. Validate and install the Helm chart

The chart is located at:

`projects/employee-management-benchmark/deployment/helm/employee-management/`

Lint and render it before installation:

~~~bash
helm lint projects/employee-management-benchmark/deployment/helm/employee-management

helm template employee-management \
  projects/employee-management-benchmark/deployment/helm/employee-management \
  --namespace employee-benchmark
~~~

Install or update the release. The four `workloads` indexes correspond to the order in the tracked `values.yaml`: Django API, Django frontend, Go API, Go frontend.

~~~bash
helm upgrade --install employee-management \
  projects/employee-management-benchmark/deployment/helm/employee-management \
  --namespace employee-benchmark \
  --set-string "workloads[0].image=${REGISTRY}/employee-django:1.0.1" \
  --set-string "workloads[1].image=${REGISTRY}/employee-django-frontend:1.0.1" \
  --set-string "workloads[2].image=${REGISTRY}/employee-go:1.0.1" \
  --set-string "workloads[3].image=${REGISTRY}/employee-go-frontend:1.0.1"
~~~

The chart's checked-in values currently set `CACHE_ENABLED=true` for both APIs. That means Redis must be reachable and the `redis-credentials` Secret must be correct. To run without Redis, first create and review a values override that sets `CACHE_ENABLED=false` for both API workloads; do not assume removing the Secret references alone disables cache.

## 7. Wait for workloads and run database migrations

After Helm creates the deployments, wait for the four workloads:

~~~bash
kubectl rollout status deployment/employee-django-api -n employee-benchmark --timeout=180s
kubectl rollout status deployment/employee-django-frontend -n employee-benchmark --timeout=180s
kubectl rollout status deployment/employee-go-api -n employee-benchmark --timeout=180s
kubectl rollout status deployment/employee-go-frontend -n employee-benchmark --timeout=180s

kubectl get pods,services -n employee-benchmark -o wide
kubectl get endpointslices -n employee-benchmark
~~~

Run the Django migrations against `employee_django` after the API Pod is available:

~~~bash
kubectl exec -n employee-benchmark deployment/employee-django-api -- \
  python manage.py migrate --noinput
~~~

For a fresh `employee_go` database, apply the same checked-in Django migration set to create the baseline tables expected by the Go models. The project currently does not contain a separate Go SQL migration set. This shared-schema approach follows the existing table-name mapping, but it should be checked against the Go models before using an existing or populated database.

Set `REGISTRY` as in Section 3, then create the one-off migration Job:

~~~bash
cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: worksync-go-schema-init
  namespace: employee-benchmark
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 3600
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: migrate
          image: "${REGISTRY}/employee-django:1.0.1"
          imagePullPolicy: IfNotPresent
          command: ["python", "manage.py", "migrate", "--noinput"]
          env:
            - name: DJANGO_DEBUG
              value: "False"
            - name: DJANGO_SECRET_KEY
              valueFrom:
                secretKeyRef:
                  name: employee-django-credentials
                  key: DJANGO_SECRET_KEY
            - name: DB_HOST
              value: postgres-primary.databases.svc.cluster.local
            - name: DB_PORT
              value: "5432"
            - name: DB_NAME
              value: employee_go
            - name: DB_USER
              value: employee_go
            - name: DB_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: employee-go-credentials
                  key: DB_PASSWORD
EOF
~~~

Wait for the Job and inspect its output:

~~~bash
kubectl wait -n employee-benchmark \
  --for=condition=complete job/worksync-go-schema-init --timeout=180s

kubectl logs -n employee-benchmark job/worksync-go-schema-init
~~~

Do not run schema initialization blindly against an existing or populated database. Take a backup first and review its Django migration state. The Go `cmd/schema-check` utility verifies that required tables can be queried; it does not create them.


## 8. Verify API and frontend access

Check the backend health endpoints from inside the cluster:

~~~bash
kubectl exec -n employee-benchmark deployment/employee-django-api -- \
  python -c "import urllib.request; print(urllib.request.urlopen('http://employee-django-api:8000/health/').read().decode())"

kubectl exec -n employee-benchmark deployment/employee-django-api -- \
  python -c "import urllib.request; print(urllib.request.urlopen('http://employee-go-api:8080/health').read().decode())"
~~~

Set a reachable worker address and check the frontends:

~~~bash
export WORKER_IP=192.168.122.21

curl --fail --show-error "http://${WORKER_IP}:30080/health"
curl --fail --show-error "http://${WORKER_IP}:30081/health"
~~~

**Health-check limitation:** the frontend `/health` path returns a static response from Nginx. It verifies that the frontend container is responding, not that the API or database is healthy. The in-cluster API checks above verify the backend health handlers. Finally, open the two frontend URLs in a browser and register a test employee through each implementation.

If a Pod does not start, inspect events and logs before changing configuration:

~~~bash
kubectl get pods -n employee-benchmark -o wide
kubectl describe pods -n employee-benchmark
kubectl logs -n employee-benchmark deployment/employee-django-api
kubectl logs -n employee-benchmark deployment/employee-go-api
~~~

Do not share Secret values or unredacted environment dumps when asking for help.

## 9. Run a benchmark smoke test

The benchmark runner uses an administrator account and prompts for its password. A regular self-registered employee account is not sufficient for the read-only admin dashboard workload. Create an administrator account for each backend before using the admin UI or running the k6 smoke tests.

For Django, the custom user manager assigns the admin role when `createsuperuser` is used:

~~~bash
kubectl exec -it -n employee-benchmark deployment/employee-django-api -- \
  python manage.py createsuperuser
~~~

For Go, the repository includes `backend/go/cmd/admin-provision`. It creates the fixed account `go.admin.test@example.com` if it does not already exist. Run it from a workstation with Go 1.25.14+ installed. In one terminal, forward the PostgreSQL primary Service:

~~~bash
kubectl port-forward -n databases svc/postgres-primary 15432:5432
~~~

In a second terminal:

~~~bash
cd projects/employee-management-benchmark/backend/go

bash <<'BASH'
set -euo pipefail
set +x
read -r -s -p "Password for employee_go database role: " DB_PASSWORD
printf '\n'
read -r -s -p "Password for Go admin account (8+ characters): " ADMIN_PASSWORD
printf '\n'

DB_HOST=127.0.0.1 \
DB_PORT=15432 \
DB_NAME=employee_go \
DB_USER=employee_go \
DB_PASSWORD="$DB_PASSWORD" \
ADMIN_PASSWORD="$ADMIN_PASSWORD" \
go run ./cmd/admin-provision

unset DB_PASSWORD ADMIN_PASSWORD
BASH
~~~

Keep the port-forward running while the provisioning command executes. The helper does not print or retrieve an existing account password; if the account already exists, it makes no changes.

~~~bash
cd projects/employee-management-benchmark/benchmarks

./benchmark.sh smoke django
./benchmark.sh smoke go
~~~

The current benchmark runner is Cilium-specific. Historical Calico results are archived; changing the runner's CNI label alone does not recreate a Calico environment. See the [matched CNI comparison report](projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md) for the methodology and comparability limits.

## 10. Configuration reference

| File | What it controls |
|---|---|
| `deployment/helm/employee-management/values.yaml` | Image references, replicas, ports, probes, resource requests/limits, DB and Redis environment variables, Secret references |
| `deployment/helm/employee-management/templates/deployments.yaml` | Deployment rendering, container ports, probes, resources, Nginx ConfigMap mounts |
| `deployment/helm/employee-management/templates/services.yaml` | API ClusterIP and frontend NodePort Services |
| `deployment/helm/employee-management/templates/configmaps.yaml` | Frontend Nginx reverse-proxy routes |
| `backend/django/config/settings.py` | Django DB, secret key, debug, allowed hosts, JWT, and cache settings |
| `backend/go/database/database.go` | Go PostgreSQL connection environment variables |
| `frontend/.env.example` | Local-development Vite API base URL |
| `frontend/Dockerfile` | Vite build argument and Nginx image |
| `backend/django/Dockerfile` | Django/Gunicorn image build |
| `backend/go/Dockerfile` | Multi-stage Go API image build |

The application environment variables and required Secret keys are defined in the Helm values. When changing a variable name or Secret key, update the deployment values and the application code together. For deployments on a different node network, update `DJANGO_ALLOWED_HOSTS` in the Helm values to include the hostnames/IPs used to reach Django; the committed list contains the captured homelab addresses.

## 11. Full platform deployment path

For a new platform, use the detailed documentation in this order:

1. [Host, VM, and node preparation](docs/pre-kubernetes-host-and-vm-preparation.md)
2. [Virtualization and node bootstrap](docs/virtualization-and-node-bootstrap.md)
3. [Kubespray and Kubernetes deployment](docs/kubespray-and-kubernetes-deployment.md)
4. [Cilium, eBPF, VXLAN, and Hubble](docs/cilium-networking-and-hubble.md)
5. [Persistent storage with Piraeus, LINSTOR, and DRBD](docs/persistent-storage-piraeus-linstor-drbd.md)
6. [PostgreSQL HA with Patroni and Redis Sentinel](docs/database-ha-patroni-redis-sentinel.md)
7. Return to this guide for WorkSync.

The [architecture guide](docs/architecture.md) explains how the components connect. The [operations and recovery guide](docs/operations-and-recovery.md) covers inspection and recovery boundaries.

## 12. Fresh-cluster and configuration warnings

The repository records a working lab, but it is not yet a fully automated, fresh-host-to-application deployment kit. In particular:

- **Infrastructure is a separate step:** the rebuild branch contains a Cilium-first Kubespray profile for fresh Ubuntu VMs. Follow [REBUILD.md](REBUILD.md) to create the host and cluster first. `scripts/deploy-cluster.sh` is a fresh-cluster deployment wrapper, not an in-place upgrade tool; do not run it against the previous live cluster.
- **Patroni authentication:** the fresh-build Patroni manifests now allow the Cilium Pod CIDR `10.234.0.0/16` and a separate loopback replication connection. The previous runtime snapshot had old Calico-era rules and a local replication-authentication issue. After a fresh Patroni initialization, inspect the generated `pg_hba.conf` and prove replica authentication; an already-initialized Patroni cluster may not adopt `bootstrap.pg_hba` changes automatically.
- **Custom Patroni image:** the Patroni StatefulSet references `localhost/patroni:4.1.5-pg18.7` with `imagePullPolicy: Never`. Build and distribute that image to the target nodes or change the manifest to a registry image before deploying the database.
- **Secrets are intentionally absent:** populated Kubernetes Secret values, database passwords, Django keys, Redis passwords, and JWT keys are not stored in Git. Supply them from a secure source.
- **Database initialization is partly manual:** the Go backend does not auto-migrate. This guide shows how the current Django migration set can initialize the Go database baseline, but a dedicated versioned Go migration/SQL artifact would make that contract stronger.
- **Redis release prerequisites:** the Redis values file assumes an existing Secret and a compatible Bitnami Redis chart. Verify the chart version, rendered values, and Secret key before installing or upgrading it.
- **No complete local stack launcher:** the repository does not currently include a top-level Compose file or one command that provisions VMs, Kubernetes, storage, databases, secrets, images, and WorkSync end to end.

The captured lab has one control-plane/etcd node and two workers, each originally provisioned with 2 vCPU and 4 GiB RAM. It is resource-constrained and does not provide control-plane or etcd high availability. Treat it as a learning environment, not a production deployment template.

## 13. Automated WorkSync deployment validation

The repository includes an automated [WorkSync build and deployment smoke workflow](.github/workflows/worksync-deployment-smoke.yml). It runs on relevant pushes and pull requests and can also be started manually.

The workflow checks the application and deployment path in two stages:

1. Runs Go tests, frontend lint and production build, Django system checks, Helm lint, and Helm template rendering.
2. Builds the four application images, creates a disposable Kubernetes 1.36.4 cluster with Kind, starts an ephemeral PostgreSQL instance, creates the two application databases and roles, installs the Helm release, runs the Django migration set against both databases, and checks the Django API, Go API, and both Nginx frontend health endpoints. It also checks that the frontend Services retain NodePorts 30080 and 30081.

**Test boundary:** the disposable test disables Redis caching and uses standalone temporary PostgreSQL. It validates the WorkSync image build and basic Kubernetes application deployment; it does not validate Redis Sentinel or Patroni failover, LINSTOR/DRBD persistence, Cilium/eBPF/Hubble networking, host/VM provisioning, external registry authentication, LAN reachability of the NodePorts, or the k6 benchmark thresholds. Those remain separate platform and operational tests. A passing workflow must not be read as proof that the whole homelab can be reproduced or recovered from scratch.

## 14. Related documentation

- [WorkSync project README](projects/employee-management-benchmark/README.md)
- [WorkSync deployment and benchmarking guide](docs/work-sync-application-and-benchmarking.md)
- [Matched Calico/Cilium benchmark report](projects/employee-management-benchmark/benchmarks/reports/cni-comparison-report.md)
- [Lab architecture](docs/architecture.md)
- [PostgreSQL HA and Redis Sentinel](docs/database-ha-patroni-redis-sentinel.md)
- [Operations, backup and recovery](docs/operations-and-recovery.md)
