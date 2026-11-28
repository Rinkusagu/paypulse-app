"""Unit tests for payment-api validation and health endpoints."""

from __future__ import annotations

from datetime import datetime, timezone
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

from tests.conftest import prefer_service


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317")
    prefer_service("payment-api")
    with patch("opentelemetry.exporter.otlp.proto.grpc.trace_exporter.OTLPSpanExporter"), patch(
        "opentelemetry.exporter.otlp.proto.grpc.metric_exporter.OTLPMetricExporter"
    ):
        from app import main as payment_main

        payment_main._redis = None
        mock_redis = MagicMock()
        mock_redis.ping.return_value = True
        mock_redis.rpush.return_value = 1
        with patch.object(payment_main, "get_redis", return_value=mock_redis):
            yield TestClient(payment_main.app), mock_redis


def test_health(client):
    api, _ = client
    resp = api.get("/health")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"


def test_ready_ok(client):
    api, _ = client
    resp = api.get("/ready")
    assert resp.status_code == 200
    assert resp.json()["redis"] is True


def test_pay_accepts_valid_payload(client):
    api, mock_redis = client
    resp = api.post(
        "/pay",
        json={
            "amount": 42.5,
            "currency": "usd",
            "merchant_id": "m-1",
            "customer_id": "c-1",
        },
    )
    assert resp.status_code == 202
    body = resp.json()
    assert body["status"] == "queued"
    assert "transaction_id" in body
    assert mock_redis.rpush.called


def test_pay_rejects_invalid_amount(client):
    api, _ = client
    resp = api.post(
        "/pay",
        json={
            "amount": -1,
            "currency": "USD",
            "merchant_id": "m-1",
            "customer_id": "c-1",
        },
    )
    assert resp.status_code == 422


def test_pay_rejects_bad_currency(client):
    api, _ = client
    resp = api.post(
        "/pay",
        json={
            "amount": 10,
            "currency": "US",
            "merchant_id": "m-1",
            "customer_id": "c-1",
        },
    )
    assert resp.status_code == 422


def test_list_transactions(client):
    api, _ = client
    from app import main as payment_main

    mock_cur = MagicMock()
    mock_cur.fetchall.return_value = [
        (
            "11111111-1111-1111-1111-111111111111",
            10.5,
            "USD",
            "m-1",
            "c-1",
            "committed",
            datetime.now(timezone.utc),
        )
    ]
    mock_conn = MagicMock()
    mock_conn.cursor.return_value.__enter__.return_value = mock_cur
    mock_conn.cursor.return_value.__exit__.return_value = False

    with patch.object(payment_main, "db_conn") as db:
        db.return_value.__enter__.return_value = mock_conn
        db.return_value.__exit__.return_value = False
        resp = api.get("/transactions")
    assert resp.status_code == 200
    body = resp.json()
    assert len(body) == 1
    assert body[0]["currency"] == "USD"
