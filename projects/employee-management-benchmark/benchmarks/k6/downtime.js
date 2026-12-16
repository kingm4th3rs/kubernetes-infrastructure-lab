import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const DURATION = __ENV.DURATION || '5m';

export const options = {
  scenarios: {
    availability_during_restart: {
      executor: 'constant-vus',
      vus: 1,
      duration: DURATION,
    },
  },
};

export default function () {
  const response = http.get(`${BASE_URL}/health`, {
    tags: { name: 'health_check' },
    timeout: '5s',
  });

  check(response, {
    'health endpoint returns HTTP 200': (r) => r.status === 200,
    'health endpoint returns healthy': (r) =>
      r.status === 200 && r.body.trim() === 'healthy',
  });

  sleep(1);
}
