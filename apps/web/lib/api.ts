export type PaymentRequest = {
  amount: number;
  currency: string;
  merchant_id: string;
  customer_id: string;
};

export type PaymentAccepted = {
  transaction_id: string;
  status: string;
};

export type Transaction = {
  transaction_id: string;
  amount: number;
  currency: string;
  merchant_id: string;
  customer_id: string;
  status: string;
  created_at: string;
};

function resolveApiUrl(): string {
  if (typeof window === "undefined") {
    return (
      process.env.INTERNAL_API_URL ||
      process.env.NEXT_PUBLIC_API_URL ||
      "http://localhost:8000"
    );
  }
  return process.env.NEXT_PUBLIC_API_URL || "http://localhost:8000";
}

export function getApiUrl(): string {
  return process.env.NEXT_PUBLIC_API_URL || "http://localhost:8000";
}

export async function submitPayment(payload: PaymentRequest): Promise<PaymentAccepted> {
  const res = await fetch(`${resolveApiUrl()}/pay`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (!res.ok) {
    const detail = await res.text();
    throw new Error(detail || `Payment failed (${res.status})`);
  }
  return res.json();
}

export async function listTransactions(limit = 20): Promise<Transaction[]> {
  const res = await fetch(`${resolveApiUrl()}/transactions?limit=${limit}`, {
    cache: "no-store",
  });
  if (!res.ok) {
    const detail = await res.text();
    throw new Error(detail || `Failed to load transactions (${res.status})`);
  }
  return res.json();
}
