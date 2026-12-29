#!/usr/bin/env python3
"""Generate realistic traffic against TaskFlow so the Grafana dashboards have something to show.

Standard library only (no pip install needed) - a good example of a small,
self-contained ops script: argument parsing, threads, graceful Ctrl+C, a summary.

Examples:
    python3 scripts/loadgen.py                                  # 5 req/s for 60 s
    python3 scripts/loadgen.py --rps 20 --duration 300
    python3 scripts/loadgen.py --url http://localhost:8080 --users 5
"""

from __future__ import annotations

import argparse
import json
import random
import signal
import sys
import threading
import time
import urllib.error
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

stop = threading.Event()
stats: Counter[str] = Counter()
stats_lock = threading.Lock()


def request(base: str, method: str, path: str, token: str | None = None, body: dict | None = None) -> int:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            status = resp.status
            resp.read()
    except urllib.error.HTTPError as err:
        status = err.code
    except (urllib.error.URLError, TimeoutError):
        status = 0
    with stats_lock:
        stats[f"{status // 100}xx" if status else "conn_error"] += 1
    return status


def register(base: str, name: str, attempts: int = 5) -> str:
    """Create a test user. Retries, because the API may be failing on purpose (chaos labs)."""
    for attempt in range(1, attempts + 1):
        body = {"username": f"{name}-{random.randint(1000, 999999)}"}
        req = urllib.request.Request(base + "/api/v1/users", data=json.dumps(body).encode(), method="POST")
        req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                return str(json.loads(resp.read())["api_token"])
        except urllib.error.HTTPError:
            if attempt == attempts:
                raise
            time.sleep(0.5 * attempt)
    raise RuntimeError("unreachable")


def one_iteration(base: str, tokens: list[str]) -> None:
    token = random.choice(tokens)
    roll = random.random()
    if roll < 0.45:
        request(base, "GET", "/api/v1/tasks", token)
    elif roll < 0.75:
        request(
            base, "POST", "/api/v1/tasks", token, {"title": "load test", "priority": random.randint(1, 5)}
        )
    elif roll < 0.85:
        # random ids -> many 404s, like real users following stale links
        request(base, "GET", f"/api/v1/tasks/{random.randint(1, 500)}", token)
    elif roll < 0.95:
        request(base, "GET", "/api/v1/users/me", token)
    else:
        request(base, "GET", "/api/v1/tasks", "tf_invalid-token")  # 401s


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--url", default="http://localhost:8000", help="base URL of the API")
    parser.add_argument("--rps", type=float, default=5.0, help="requests per second")
    parser.add_argument("--duration", type=int, default=60, help="seconds to run (0 = until Ctrl+C)")
    parser.add_argument("--users", type=int, default=3, help="how many test users to create")
    args = parser.parse_args()
    base = args.url.rstrip("/")

    signal.signal(signal.SIGINT, lambda *_: stop.set())
    try:
        tokens = [register(base, f"load{i}") for i in range(args.users)]
    except (urllib.error.URLError, OSError) as err:
        print(f"Cannot reach {base}: {err}", file=sys.stderr)
        return 1

    print(f"Sending ~{args.rps} req/s to {base} - Ctrl+C to stop")
    started = time.monotonic()
    interval = 1.0 / args.rps
    with ThreadPoolExecutor(max_workers=32) as pool:
        next_at = time.monotonic()
        last_print = 0.0
        while not stop.is_set():
            if args.duration and time.monotonic() - started >= args.duration:
                break
            pool.submit(one_iteration, base, tokens)
            next_at += interval
            time.sleep(max(0.0, next_at - time.monotonic()))
            if time.monotonic() - last_print >= 5:
                last_print = time.monotonic()
                with stats_lock:
                    sys.stdout.write(f"\r{dict(stats)}   ")
                    sys.stdout.flush()

    elapsed = time.monotonic() - started
    total = sum(stats.values())
    print(f"\n\nDone: {total} requests in {elapsed:.0f}s ({total / max(elapsed, 1):.1f} req/s)")
    for key in sorted(stats):
        print(f"  {key:>10}: {stats[key]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
