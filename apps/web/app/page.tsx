import { PaymentForm } from "@/components/PaymentForm";
import { getApiUrl } from "@/lib/api";

export default function HomePage() {
  return (
    <>
      <section className="hero">
        <p className="eyebrow">Payment console</p>
        <h1 className="brand">PayPulse</h1>
        <p className="lede">
          Send a payment through the FastAPI gateway. Transactions queue in Redis,
          commit to Postgres, and show up on the ledger view.
        </p>
      </section>
      <PaymentForm />
      <p className="lede" style={{ fontSize: "0.85rem" }}>
        API: {getApiUrl()}
      </p>
    </>
  );
}
