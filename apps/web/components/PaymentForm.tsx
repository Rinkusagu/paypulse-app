"use client";

import { FormEvent, useState } from "react";
import { submitPayment } from "@/lib/api";

export function PaymentForm() {
  const [amount, setAmount] = useState("25.00");
  const [currency, setCurrency] = useState("USD");
  const [merchantId, setMerchantId] = useState("merchant-demo");
  const [customerId, setCustomerId] = useState("customer-demo");
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setPending(true);
    setMessage(null);
    setError(null);
    try {
      const result = await submitPayment({
        amount: Number(amount),
        currency,
        merchant_id: merchantId,
        customer_id: customerId,
      });
      setMessage(`Queued ${result.transaction_id}`);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Payment failed");
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="panel" onSubmit={onSubmit}>
      <div className="form-grid">
        <label>
          Amount
          <input
            required
            type="number"
            min="0.01"
            step="0.01"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
        </label>
        <label>
          Currency
          <select value={currency} onChange={(e) => setCurrency(e.target.value)}>
            <option value="USD">USD</option>
            <option value="EUR">EUR</option>
            <option value="GBP">GBP</option>
            <option value="INR">INR</option>
          </select>
        </label>
        <label>
          Merchant ID
          <input
            required
            value={merchantId}
            onChange={(e) => setMerchantId(e.target.value)}
          />
        </label>
        <label>
          Customer ID
          <input
            required
            value={customerId}
            onChange={(e) => setCustomerId(e.target.value)}
          />
        </label>
      </div>
      <div className="actions">
        <button type="submit" disabled={pending}>
          {pending ? "Sending…" : "Send payment"}
        </button>
        <a className="btn btn-ghost" href="/transactions">
          View ledger
        </a>
      </div>
      <p className={`status ${message ? "ok" : ""} ${error ? "err" : ""}`}>
        {message || error || " "}
      </p>
    </form>
  );
}
