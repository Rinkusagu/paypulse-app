"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { listTransactions, type Transaction } from "@/lib/api";

export function TransactionsClient() {
  const [rows, setRows] = useState<Transaction[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    try {
      const data = await listTransactions(50);
      setRows(data);
      setError(null);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Unable to load transactions");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load();
    const id = window.setInterval(() => {
      void load();
    }, 3000);
    return () => window.clearInterval(id);
  }, [load]);

  return (
    <>
      <section className="hero">
        <p className="eyebrow">Ledger</p>
        <h1 className="brand" style={{ fontSize: "clamp(2rem, 6vw, 3.5rem)" }}>
          Transactions
        </h1>
        <p className="lede">
          Recent commits from the ledger-worker. Auto-refreshes every 3 seconds.
        </p>
      </section>

      <div className="panel table-wrap">
        {loading && rows.length === 0 ? (
          <p className="lede">Loading…</p>
        ) : error ? (
          <p className="status err">{error}</p>
        ) : rows.length === 0 ? (
          <p className="lede">No transactions yet. Send a payment first.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Time</th>
                <th>Amount</th>
                <th>Merchant</th>
                <th>Customer</th>
                <th>Status</th>
                <th>ID</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((tx) => (
                <tr key={tx.transaction_id}>
                  <td>{new Date(tx.created_at).toLocaleString()}</td>
                  <td>
                    {tx.amount.toFixed(2)} {tx.currency}
                  </td>
                  <td>{tx.merchant_id}</td>
                  <td>{tx.customer_id}</td>
                  <td>{tx.status}</td>
                  <td style={{ fontSize: "0.8rem", color: "var(--muted)" }}>
                    {tx.transaction_id.slice(0, 8)}…
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      <div className="actions">
        <Link className="btn" href="/">
          New payment
        </Link>
        <button type="button" className="btn-ghost" onClick={() => void load()}>
          Refresh now
        </button>
      </div>
    </>
  );
}
