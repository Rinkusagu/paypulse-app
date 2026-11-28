"""Unit tests for ledger-worker commit and health endpoints."""

from __future__ import annotations

from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

from tests.conftest import prefer_service


@pytest.fixture()
def worker_module(monkeypatch):
    monkeypatch.setenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://localhost:4317")
    prefer_service("ledger-worker")
    with patch("opentelemetry.exporter.otlp.proto.grpc.trace_exporter.OTLPSpanExporter"), patch(
        "opentelemetry.exporter.otlp.proto.grpc.metric_exporter.OTLPMetricExporter"
    ):
        import app.main as ledger_main

        with patch.object(ledger_main, "start_worker_thread"):
            yield ledger_main


def test_commit_transaction_inserts(worker_module):
    payload = {
        "transaction_id": "11111111-1111-1111-1111-111111111111",
        "idempotency_key": "idem-1",
        "amount": 10.0,
        "currency": "USD",
        "merchant_id": "m-1",
        "customer_id": "c-1",
    }
    mock_cur = MagicMock()
    mock_cur.execute.return_value = 1
    mock_conn = MagicMock()
    mock_conn.cursor.return_value.__enter__.return_value = mock_cur
    mock_conn.cursor.return_value.__exit__.return_value = False

    with patch.object(worker_module, "db_conn") as db:
        db.return_value.__enter__.return_value = mock_conn
        db.return_value.__exit__.return_value = False
        inserted = worker_module.commit_transaction(payload)
    assert inserted is True
    mock_cur.execute.assert_called_once()
    mock_conn.commit.assert_called_once()


def test_commit_transaction_idempotent(worker_module):
    payload = {
        "transaction_id": "11111111-1111-1111-1111-111111111111",
        "idempotency_key": "idem-1",
        "amount": 10.0,
        "currency": "USD",
        "merchant_id": "m-1",
        "customer_id": "c-1",
    }
    mock_cur = MagicMock()
    mock_cur.execute.return_value = 0
    mock_conn = MagicMock()
    mock_conn.cursor.return_value.__enter__.return_value = mock_cur
    mock_conn.cursor.return_value.__exit__.return_value = False

    with patch.object(worker_module, "db_conn") as db:
        db.return_value.__enter__.return_value = mock_conn
        db.return_value.__exit__.return_value = False
        inserted = worker_module.commit_transaction(payload)
    assert inserted is False


def test_health_and_ready(worker_module):
    mock_redis = MagicMock()
    mock_redis.ping.return_value = True
    mock_cur = MagicMock()
    mock_cur.fetchone.return_value = (1,)
    mock_conn = MagicMock()
    mock_conn.cursor.return_value.__enter__.return_value = mock_cur
    mock_conn.cursor.return_value.__exit__.return_value = False

    with patch.object(worker_module, "redis_client", return_value=mock_redis), patch.object(
        worker_module, "db_conn"
    ) as db:
        db.return_value.__enter__.return_value = mock_conn
        db.return_value.__exit__.return_value = False
        client = TestClient(worker_module.app)
        assert client.get("/health").status_code == 200
        ready = client.get("/ready")
        assert ready.status_code == 200
        assert ready.json()["mysql"] is True
