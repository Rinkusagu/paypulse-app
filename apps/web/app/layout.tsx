import type { Metadata } from "next";
import { Figtree, Syne } from "next/font/google";
import Link from "next/link";
import "./globals.css";

const syne = Syne({
  subsets: ["latin"],
  variable: "--font-syne",
  weight: ["700", "800"],
});

const figtree = Figtree({
  subsets: ["latin"],
  variable: "--font-figtree",
  weight: ["400", "600", "700"],
});

export const metadata: Metadata = {
  title: "PayPulse",
  description: "GitOps-ready payment console",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" className={`${syne.variable} ${figtree.variable}`}>
      <body
        style={
          {
            ["--font-display" as string]: "var(--font-syne), sans-serif",
            ["--font-body" as string]: "var(--font-figtree), sans-serif",
          } as React.CSSProperties
        }
      >
        <main className="shell">
          <nav className="nav">
            <Link href="/" style={{ fontFamily: "var(--font-display)", fontWeight: 800 }}>
              PayPulse
            </Link>
            <div className="nav-links">
              <Link href="/">Pay</Link>
              <Link href="/transactions">Transactions</Link>
            </div>
          </nav>
          {children}
        </main>
      </body>
    </html>
  );
}
