"use client";

// The closing instrument, at rest. Its drum keeps the trace the visitor drew in the hero,
// held in memory for this visit only.
import { useEffect, useState } from "react";
import VaneScene from "../vane/VaneScene";
import { readTrace, subscribeTrace } from "../../lib/traceStore";
import { Chip } from "../ui";

export default function FinalScene() {
  const [t, setT] = useState(() => readTrace());
  useEffect(() => subscribeTrace(setT), []);
  const has = t.curve.length > 1;
  return (
    <div className="stack g8" style={{ position: "relative" }}>
      <div className="row-wrap" style={{ justifyContent: "space-between" }}>
        <Chip kind="illustrative" detail="belief 0 · at rest" />
        <span className="note">{t.touched ? "THE TRACE ON THE DRUM IS THE ONE YOU DREW ABOVE." : "THE DRUM KEEPS THE HERO’S TRACE. MOVE THE POINTER ACROSS THE HERO TO DRAW YOUR OWN."}</span>
      </div>
      <VaneScene
        id="final"
        ticks={0}
        wind="none"
        drum={has ? { curve: t.curve, quote: t.quote } : null}
        label="The vane at rest above the rose, belief zero. The barograph drum behind it keeps the trace drawn during this visit."
      />
    </div>
  );
}
