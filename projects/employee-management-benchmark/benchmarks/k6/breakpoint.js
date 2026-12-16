import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const EMAIL = __ENV.EMAIL;
const PASSWORD = __ENV.K6_PASSWORD;
const BACKEND = __ENV.BACKEND;
const SLEEP_SECONDS = Number(__ENV.SLEEP_SECONDS || 1);

let accessToken;
let refreshToken;
let lastRefresh = Date.now();

const headers = () => ({
  Authorization: `Bearer ${accessToken}`,
  'Content-Type': 'application/json',
});

function extractTokens(body) {
  if (BACKEND === 'django') {
    return {
      access: body?.data?.access,
      refresh: body?.data?.refresh,
    };
  }

  return {
    access: body?.access,
    refresh: body?.refresh,
  };
}

function login() {
  const response = http.post(
    `${BASE_URL}/api/auth/login`,
    JSON.stringify({ email: EMAIL, password: PASSWORD }),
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

  const tokens = extractTokens(response.json());

  if (!tokens.access || !tokens.refresh) {
    throw new Error('Login response does not contain both tokens.');
  }

  accessToken = tokens.access;
  refreshToken = tokens.refresh;
  lastRefresh = Date.now();
}

function refreshAccessToken() {
  const response = http.post(
    `${BASE_URL}/api/auth/refresh`,
    JSON.stringify({ refresh: refreshToken }),
    {
      headers: { 'Content-Type': 'application/json' },
      tags: { name: 'token_refresh' },
    }
  );

  check(response, {
    'token refresh returns HTTP 200': (r) => r.status === 200,
  });

  if (response.status !== 200) {
    throw new Error(`Token refresh failed: HTTP ${response.status}`);
  }

  const body = response.json();

  if (!body.access || !body.refresh) {
    throw new Error('Refresh response does not contain both tokens.');
  }

  accessToken = body.access;
  refreshToken = body.refresh;
  lastRefresh = Date.now();
}

function authenticatedGet(path, name) {
  const response = http.get(`${BASE_URL}${path}`, {
    headers: headers(),
    tags: { name },
  });

  check(response, {
    [`${name} returns HTTP 200`]: (r) => r.status === 200,
    [`${name} returns success true`]: (r) => r.json('success') === true,
  });
}

export const options = {
  scenarios: {
    breakpoint_test: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { duration: '30s', target: 10 },
        { duration: '30s', target: 20 },
        { duration: '30s', target: 40 },
        { duration: '30s', target: 60 },
        { duration: '30s', target: 80 },
        { duration: '30s', target: 100 },
        { duration: '30s', target: 125 },
        { duration: '30s', target: 150 },
        { duration: '15s', target: 0 },
      ],
      gracefulRampDown: '15s',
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

  return { ready: true };
}

export default function () {
  if (!accessToken) {
    login();
  }

  if (Date.now() - lastRefresh > 10 * 60 * 1000) {
    refreshAccessToken();
  }

  const operations = [
    ['/api/admin/dashboard', 'admin_dashboard'],
    ['/api/admin/employees', 'admin_employees'],
    ['/api/attendance/my-history', 'attendance_history'],
    ['/api/leave/my-requests', 'my_leave_requests'],
    ['/api/admin/attendance', 'admin_attendance'],
    ['/api/admin/leave-requests', 'admin_leave_requests'],
  ];

  for (const [path, name] of operations) {
    authenticatedGet(path, name);
  }

  sleep(SLEEP_SECONDS);
}
