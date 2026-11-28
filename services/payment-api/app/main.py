"""PayPulse payment-api: validate /pay payloads and enqueue to Redis."""

from __future__ import annotations

import json
import os
import time
import uuid
from contextlib import contextmanager
from datetime import datetime
from typing import Any, Iterator

import pymysql
import redis
from fastapi import FastAPI, HTTPException, Query, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse
from pymysql.connections import Connection
from pydantic import BaseModel, Field, field_validator

from app.otel_setup import setup_otel

REDIS_HOST = os.getenv("REDIS_HOST", "localhost")
REDIS_PORT = int(os.getenv("REDIS_PORT", "6379"))
REDIS_QUEUE = os.getenv("REDIS_QUEUE", "paypulse:transactions")
MYSQL_HOST = os.getenv("MYSQL_HOST", "localhost")
MYSQL_PORT = int(os.getenv("MYSQL_PORT", "3306"))
MYSQL_USER = os.getenv("MYSQL_USER", "paypulse")
MYSQL_PASSWORD = os.getenv("MYSQL_PASSWORD", "changeme_local_only")
MYSQL_DATABASE = os.getenv("MYSQL_DATABASE", "paypulse")
CORS_ORIGINS = [
    o.strip()
    for o in os.getenv(
        "CORS_ORIGINS",
        "http://localhost:3000,http://127.0.0.1:3000",
    ).split(",")
    if o.strip()
]
SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "payment-api")
# Public URL prefix when behind Ingress (e.g. /pay-api). Empty for Compose.
API_PUBLIC_PREFIX = os.getenv("API_PUBLIC_PREFIX", "").rstrip("/")
WEB_PUBLIC_URL = os.getenv("WEB_PUBLIC_URL", "http://localhost:8080")

success_counter, failed_counter, duration_hist = setup_otel(SERVICE_NAME)

app = FastAPI(
    title="PayPulse payment-api",
    version="1.0.0",
    root_path=API_PUBLIC_PREFIX or "",
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
_redis: redis.Redis | None = None


class PaymentRequest(BaseModel):
    amount: float = Field(..., gt=0, description="Payment amount must be positive")
    currency: str = Field(..., min_length=3, max_length=3)
    merchant_id: str = Field(..., min_length=1, max_length=64)
    customer_id: str = Field(..., min_length=1, max_length=64)
    idempotency_key: str | None = Field(default=None, max_length=128)

    @field_validator("currency")
    @classmethod
    def currency_upper(cls, value: str) -> str:
        value = value.upper()
        if not value.isalpha():
            raise ValueError("currency must be a 3-letter ISO code")
        return value


class PaymentAccepted(BaseModel):
    transaction_id: str
    status: str = "queued"


class TransactionOut(BaseModel):
    transaction_id: str
    amount: float
    currency: str
    merchant_id: str
    customer_id: str
    status: str
    created_at: datetime


def get_redis() -> redis.Redis:
    global _redis
    if _redis is None:
        _redis = redis.Redis(
            host=REDIS_HOST,
            port=REDIS_PORT,
            decode_responses=True,
            socket_connect_timeout=2,
            socket_timeout=2,
        )
    return _redis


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
        autocommit=True,
    )
    try:
        yield conn
    finally:
        conn.close()


@app.get("/", response_class=HTMLResponse)
def root() -> str:
    p = API_PUBLIC_PREFIX
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>PayPulse API</title>
<style>
body{{font-family:Segoe UI,Arial,sans-serif;margin:2rem;background:#0c2433;color:#e8f2f6}}
a{{color:#2ec4b6;margin-right:1rem}} li{{margin:.4rem 0}}
</style></head>
<body>
<h1>PayPulse payment-api (FastAPI)</h1>
<p>Service is running. Useful links:</p>
<ul>
  <li><a href="{p}/health">{p}/health</a></li>
  <li><a href="{p}/ready">{p}/ready</a></li>
  <li><a href="{p}/transactions">{p}/transactions</a></li>
  <li><a href="{WEB_PUBLIC_URL}">Web UI (Pay)</a></li>
  <li><a href="{WEB_PUBLIC_URL}/transactions">Web Transactions</a></li>
</ul>
</body></html>"""


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "service": SERVICE_NAME}


@app.get("/ready")
def ready() -> dict[str, Any]:
    try:
        if get_redis().ping():
            return {"status": "ready", "redis": True}
    except redis.RedisError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=f"redis unavailable: {exc}",
        ) from exc
    raise HTTPException(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        detail="redis unavailable",
    )


def _fetch_transactions(limit: int) -> list[TransactionOut]:
    sql = """
        SELECT transaction_id, amount, currency, merchant_id, customer_id, status, created_at
        FROM transactions
        ORDER BY created_at DESC
        LIMIT %s
    """
    try:
        with db_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(sql, (limit,))
                rows = cur.fetchall()
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=f"mysql unavailable: {exc}",
        ) from exc

    return [
        TransactionOut(
            transaction_id=row[0],
            amount=float(row[1]),
            currency=row[2],
            merchant_id=row[3],
            customer_id=row[4],
            status=row[5],
            created_at=row[6],
        )
        for row in rows
    ]


@app.get("/transactions", response_model=list[TransactionOut])
def list_transactions(limit: int = Query(default=20, ge=1, le=100)) -> list[TransactionOut]:
    """JSON API used by the Next.js web UI (not a browser page)."""
    return _fetch_transactions(limit)


@app.post("/pay", response_model=PaymentAccepted, status_code=status.HTTP_202_ACCEPTED)
def pay(payload: PaymentRequest) -> PaymentAccepted:
    started = time.perf_counter()
    transaction_id = str(uuid.uuid4())
    message = {
        "transaction_id": transaction_id,
        "amount": payload.amount,
        "currency": payload.currency,
        "merchant_id": payload.merchant_id,
        "customer_id": payload.customer_id,
        "idempotency_key": payload.idempotency_key or transaction_id,
    }
    try:
        get_redis().rpush(REDIS_QUEUE, json.dumps(message))
        success_counter.add(1, {"currency": payload.currency})
        duration_hist.record(
            (time.perf_counter() - started) * 1000,
            {"outcome": "success"},
        )
        return PaymentAccepted(transaction_id=transaction_id)
    except Exception as exc:  # noqa: BLE001 - surface as failed payment metric
        failed_counter.add(1, {"reason": type(exc).__name__})
        duration_hist.record(
            (time.perf_counter() - started) * 1000,
            {"outcome": "failed"},
        )
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=f"failed to enqueue payment: {exc}",
        ) from exc
