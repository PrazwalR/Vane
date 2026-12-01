import type { Metadata } from "next";
import LiveDashboard from "../../components/live/LiveDashboard";

export const metadata: Metadata = {
  title: "Live",
  description: "The VANE hook on Ethereum Sepolia, read live in your browser: belief, gain, variance ratio, reserves, swaps, estimator and parameters. Read-only, no wallet.",
};

export default function LivePage() {
  return (
    <main>
      <LiveDashboard />
    </main>
  );
}
