# WorkSync shared frontend

This directory contains the single React/TypeScript frontend used by both WorkSync backend implementations.

The same frontend source and page components are deployed against:

- Django API through the Django frontend deployment.
- Go API through the Go frontend deployment.

The Kubernetes Deployments have separate Nginx ConfigMaps so requests under `/api/` are proxied to the matching backend Service. This is a shared frontend codebase, not two independently maintained frontends.

## Main source areas

| Path | Purpose |
|---|---|
| `src/App.tsx` | Browser routes and role-based page groups |
| `src/api/` | Shared Axios client and API request helpers |
| `src/context/AuthContext.tsx` | Login state, session restoration, and logout |
| `src/components/ProtectedRoute.tsx` | Employee/admin route protection |
| `src/pages/employee/` | Employee dashboard, attendance, leave, and profile |
| `src/pages/admin/` | Admin dashboard, employee list, attendance, leave review, and profile |
| `.env.example` | Default Vite API base URL for local development |
| `Dockerfile` | Vite production build packaged in Nginx |
| `nginx.conf` | Base Nginx configuration used in the frontend image |

## Development

From this directory:

~~~bash
cp .env.example .env
npm ci
npm run dev
~~~

The example file sets `VITE_API_BASE_URL=http://localhost:8000`. Change it to the backend address being tested before starting Vite.

Build and lint:

~~~bash
npm run lint
npm run build
~~~

The Dockerfile accepts `VITE_API_BASE_URL` as a build argument. Vite embeds that value into the static bundle during the image build, so changing a container environment variable after the image has been built does not rewrite it.

## Backend-specific Kubernetes routing

The Helm chart creates two frontend Deployments from the shared source images and mounts different Nginx configuration ConfigMaps:

- `employee-django-nginx` proxies `/api/` to `employee-django-api:8000`.
- `employee-go-nginx` proxies `/api/` to `employee-go-api:8080`.

The frontend NodePorts in the captured lab are 30080 (Django) and 30081 (Go).

## More documentation

See the [WorkSync project README](../README.md) for the application features, both backend implementations, API route compatibility, and benchmark instructions.

See the [WorkSync deployment and benchmarking guide](../../../docs/work-sync-application-and-benchmarking.md) for the end-to-end request paths, Helm deployment, k6 scenarios, result layout, and benchmark fairness caveats.
