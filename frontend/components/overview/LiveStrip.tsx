"use client";

import { useSnapshot } from "../live/useChain";
import { beliefBp, gainBpPerEther, tokens } from "../../lib/chain";
import { ago } from "../../lib/format";
import { Chip, Readout } from "../ui";
import status from "../../generated/status.json";

/** The first live readings a visitor sees, under the hero. Zero and unreadable never look alike. */
export default function LiveStrip({ simCut }: { simCut: string }) {
  const { snap, phase, now } = useSnapshot();
  const fresh = snap ? `read ${ago((now - snap.readAt) / 1000)}` : "";
  const unread = (label: string) => (
    <div className="cell unread">
      <div className="label">{label}</div>
      <div className="v dim">—</div>
      <div>
        <span className="unread-tag">{phase === "loading" ? "Reading Sepolia…" : "Unread · not zero"}</span>
      </div>
    </div>
  );
  const bp = snap ? beliefBp(snap.belief) : 0;
  return (
    <section aria-label="Live readings from Sepolia" style={{ borderTop: "1px solid var(--rule)", borderBottom: "1px solid var(--rule)" }}>
      <div className="wrap" style={{ paddingLeft: 0, paddingRight: 0 }}>
        <div className="cells" style={{ gridTemplateColumns: "repeat(auto-fit, minmax(210px, 1fr))", border: 0 }}>
          {snap ? (
            <Readout
              label="Belief · live pool"
              value={bp === 0 ? "0" : (bp > 0 ? "+" : "−") + Math.abs(bp).toFixed(2)}
              unit="bp"
              live
              detail={fresh}
              note={bp === 0 ? "At rest. Nobody is trending the pool." : "The live pool’s belief."}
            />
          ) : (
            unread("Belief · live pool")
          )}
          {snap ? (
            <Readout label="Gain κ" value={snap.kappa === 0n ? "0" : gainBpPerEther(snap.kappa, snap.config.flowUnit).toFixed(3)} unit="bp / ETH" live detail="Sepolia" note={snap.kappa === 0n ? "Zero: no trend, nothing to correct." : undefined} />
          ) : (
            unread("Gain κ")
          )}
          {snap ? (
            <Readout label="Reserves" value={`${tokens(snap.reserve0).toLocaleString("en-US")} / ${tokens(snap.reserve1).toLocaleString("en-US")}`} live detail="VANE-A / VANE-B" />
          ) : (
            unread("Reserves")
          )}
          <Readout label="Tests" value={`${status.tests} + ${status.rustTests}`} detail={`CI · ${status.generatedAt}`} note="Solidity + replay engine" />
          <div className="cell">
            <div className="label">Simulated LVR cut</div>
            <div className="v">{simCut}</div>
            <div className="n">Strongest trend, shipped parameters.</div>
            <div>
              <Chip kind="simulation" detail="5 seeds · momentum 0.95" />
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
