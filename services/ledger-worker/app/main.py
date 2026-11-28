"""PayPulse ledger-worker: consume Redis queue and commit to MySQL."""

from __future__ import annotations

import json
import logging
import os
import threading
import time
from contextlib import asynccontextmanager, contextmanager
from typing import Any, Iterator

import pymysql
import redis
import uvicorn
from fastapi import FastAPI, HTTPException, status
from fastapi.responses import HTMLResponse
from pymysql.connections import Connection

from app.otel_setup import setup_otel

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
logger = logging.getLogger("ledger-worker")

REDIS_HOST = os.getenv("REDIS_HOST", "localhost")
REDIS_PORT = int(os.getenv("REDIS_PORT", "6379"))
REDIS_QUEUE = os.getenv("REDIS_QUEUE", "paypulse:transactions")
MYSQL_HOST = os.getenv("MYSQL_HOST", "localhost")
MYSQL_PORT = int(os.getenv("MYSQL_PORT", "3306"))
MYSQL_USER = os.getenv("MYSQL_USER", "paypulse")
MYSQL_PASSWORD = os.getenv("MYSQL_PASSWORD", "changeme_local_only")
MYSQL_DATABASE = os.getenv("MYSQL_DATABASE", "paypulse")
HEALTH_PORT = int(os.getenv("LEDGER_WORKER_HEALTH_PORT", "8001"))
SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "ledger-worker")

committed_counter, failed_counter, duration_hist = setup_otel(SERVICE_NAME)

_stop = threading.Event()


@asynccontextmanager
async def lifespan(_app: FastAPI):
    start_worker_thread()
    try:
        yield
    finally:
        _stop.set()


app = FastAPI(title="PayPulse ledger-worker", version="1.0.0", lifespan=lifespan)


def redis_client() -> redis.Redis:
    return redis.Redis(
        host=REDIS_HOST,
        port=REDIS_PORT,
        decode_responses=True,
        socket_connect_timeout=2,
        socket_timeout=5,
    )


@contextmanager
def db_conn() -> Iterator[Connection]:
    conn = pymysql.connect(
        host=MYSQL_HOST,
        port=MYSQL_PORT,
        user=MYSQL_USER,
        password=MYSQL_PASSWORD,
        database=MYSQL_DATABASE,
        connect_timeout=3,
        cursorclass=pymysql.cursors.Cursor,
        autocommit=False,
    )
    try:
        yield conn
    finally:
        conn.close()


def commit_transaction(payload: dict[str, Any]) -> bool:
    """Insert transaction idempotently. Returns True if newly inserted."""
    sql = """
        INSERT IGNORE INTO transactions (
            transaction_id, idempotency_key, amount, currency,
            merchant_id, customer_id, status
        ) VALUES (
            %(transaction_id)s, %(idempotency_key)s, %(amount)s, %(currency)s,
            %(merchant_id)s, %(customer_id)s, 'committed'
        )
    """
    with db_conn() as conn:
        with conn.cursor() as cur:
            affected = cur.execute(sql, payload)
            conn.commit()
            return affected == 1


def process_loop() -> None:
    client = redis_client()
    logger.info("ledger-worker consuming queue=%s", REDIS_QUEUE)
    while not _stop.is_set():
        try:
            item = client.blpop(REDIS_QUEUE, timeout=2)
            if not item:
                continue
            _, raw = item
            started = time.perf_counter()
            payload = json.loads(raw)
            commit_transaction(payload)
            committed_counter.add(1)
            duration_hist.record(
                (time.perf_counter() - started) * 1000,
                {"outcome": "success"},
            )
            logger.info("committed transaction_id=%s", payload.get("transaction_id"))
        except Exception as exc:  # noqa: BLE001
            failed_counter.add(1, {"reason": type(exc).__name__})
            logger.exception("failed to process message: %s", exc)
            time.sleep(1)


@app.get("/", response_class=HTMLResponse)
def root() -> str:
    return """<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>PayPulse Worker</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;margin:2rem;background:#0c2433;color:#e8f2f6}
a{color:#2ec4b6;margin-right:1rem} li{margin:.4rem 0}
</style></head>
<body>
<h1>PayPulse ledger-worker</h1>
<p>Background worker is running (Redis → MySQL).</p>
<ul>
  <li><a href="/health">/health</a></li>
  <li><a href="/ready">/ready</a></li>
  <li><a href="http://localhost:3000">Web UI (Pay)</a></li>
  <li><a href="http://localhost:3000/transactions">Web Transactions</a></li>
</ul>
</body></html>"""


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "service": SERVICE_NAME}


@app.get("/ready")
def ready() -> dict[str, Any]:
    redis_ok = False
    mysql_ok = False
    try:
        redis_ok = bool(redis_client().ping())
    except redis.RedisError:
        redis_ok = False
    try:
        with db_conn() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1")
                mysql_ok = cur.fetchone() is not None
    except Exception:  # noqa: BLE001
        mysql_ok = False

    if redis_ok and mysql_ok:
        return {"status": "ready", "redis": True, "mysql": True}
    raise HTTPException(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        detail={"status": "not_ready", "redis": redis_ok, "mysql": mysql_ok},
    )


def start_worker_thread() -> None:
    thread = threading.Thread(target=process_loop, name="ledger-consumer", daemon=True)
    thread.start()


def main() -> None:
    uvicorn.run(
        "app.main:app",
        host="0.0.0.0",
        port=HEALTH_PORT,
        log_level="info",
    )


if __name__ == "__main__":
    main()
