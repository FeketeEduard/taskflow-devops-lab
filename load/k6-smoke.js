// k6 load test with pass/fail thresholds - a PERFORMANCE test, not just traffic.
//
//   k6 run load/k6-smoke.js                                  # against localhost:8000
//   k6 run -e BASE_URL=http://localhost:8080 load/k6-smoke.js
//
// If a threshold is crossed, k6 exits non-zero, so this can gate a pipeline
// ("the PR made p95 latency 3x worse" is a regression, like a failing test).
import http from "k6/http";
import { check, sleep } from "k6";

const BASE_URL = __ENV.BASE_URL || "http://localhost:8000";

export const options = {
  stages: [
    { duration: "10s", target: 10 }, // ramp up to 10 virtual users
    { duration: "30s", target: 10 }, // hold
    { duration: "10s", target: 0 },  // ramp down
  ],
  thresholds: {
    http_req_failed: ["rate<0.01"],                  // < 1% errors
    http_req_duration: ["p(95)<300", "p(99)<800"],   // latency budget in ms
    checks: ["rate>0.99"],
  },
};

// setup() runs once: create a user and share its token with all virtual users.
export function setup() {
  const res = http.post(
    `${BASE_URL}/api/v1/users`,
    JSON.stringify({ username: `k6-${Date.now()}` }),
    { headers: { "Content-Type": "application/json" } },
  );
  check(res, { "user created": (r) => r.status === 201 });
  return { token: res.json("api_token") };
}

export default function (data) {
  const params = {
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${data.token}` },
  };

  const created = http.post(`${BASE_URL}/api/v1/tasks`, JSON.stringify({ title: "k6 task" }), params);
  check(created, { "task created": (r) => r.status === 201 });

  const list = http.get(`${BASE_URL}/api/v1/tasks?limit=20`, params);
  check(list, { "list ok": (r) => r.status === 200 });

  sleep(0.5);
}
