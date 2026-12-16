import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const EMAIL = __ENV.EMAIL;
const PASSWORD = __ENV.K6_PASSWORD;
const BACKEND = __ENV.BACKEND;

const VUS = Number(__ENV.VUS || 5);
const DURATION = __ENV.DURATION || '30s';
const SLEEP_SECONDS = Number(__ENV.SLEEP_SECONDS || 1);

export const options = {
  scenarios: {
    dashboard_load: {
      executor: 'constant-vus',
      vus: VUS,
      duration: DURATION,
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    checks: ['rate>0.99'],
  },
};

export function setup() {
  if (!BASE_URL || !EMAIL || !PASSWORD || !BACKEND) {
    throw new Error(
      'BASE_URL, EMAIL, K6_PASSWORD and BACKEND are required.'
    );
  }

  if (!['django', 'go'].includes(BACKEND)) {
    throw new Error('BACKEND must be django or go.');
  }

  const response = http.post(
    `${BASE_URL}/api/auth/login`,
    JSON.stringify({
      email: EMAIL,
      password: PASSWORD,
    }),
    {
      headers: { 'Content-Type': 'application/json' },
      tags: { name: 'login' },
    }
  );

  check(response, {
    'login returns HTTP 200': (r) => r.status === 200,
  });

  if (response.status !== 200) {
    throw new Error(`Login failed: HTTP ${response.status}`);
  }

  const body = response.json();

  const token = BACKEND === 'django'
    ? body?.data?.access
    : body?.access;

  if (!token) {
    throw new Error('Access token not found in login response.');
  }

  return { token };
}

export default function (data) {
  const response = http.get(
    `${BASE_URL}/api/admin/dashboard`,
    {
      headers: {
        Authorization: `Bearer ${data.token}`,
      },
      tags: { name: 'admin_dashboard' },
    }
  );

  check(response, {
    'dashboard returns HTTP 200': (r) => r.status === 200,
    'dashboard success is true': (r) => r.json('success') === true,
    'dashboard contains metrics': (r) => r.json('data') !== null,
  });

  sleep(SLEEP_SECONDS);
}
