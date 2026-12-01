"use client";

import { useEffect, useRef, useState } from "react";
import deployments from "../../generated/deployments.json";
import { DEPLOY_BLOCK, REFRESH_MS, readBlockTimes, readHistoryFrom, readSnapshotFrom, withFallback, type Addresses, type History, type Snapshot } from "../../lib/chain";

const D = deployments["11155111"];
export const ADDR: Addresses = { hook: D.vaneHook, poolManager: D.poolManager, poolId: D.poolId, token0: D.token0, token1: D.token1 };

export type Phase = "loading" | "ok" | "error";

/** The hook's state, read every 15 s. Keeps the last good read and says when it was. */
export function useSnapshot() {
  const [snap, setSnap] = useState<Snapshot | null>(null);
  const [phase, setPhase] = useState<Phase>("loading");
  const [error, setError] = useState<string | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const busy = useRef(false);

  const read = async () => {
    if (busy.current) return;
    busy.current = true;
    try {
      const s = await withFallback((rpc) => readSnapshotFrom(rpc, ADDR, AbortSignal.timeout(12000)));
      setSnap(s);
      setPhase("ok");
      setError(null);
    } catch (e) {
      setPhase("error");
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      busy.current = false;
    }
  };

  useEffect(() => {
    read();
    const t = setInterval(() => {
      if (!document.hidden) read();
    }, REFRESH_MS);
    const c = setInterval(() => setNow(Date.now()), 1000);
    return () => {
      clearInterval(t);
      clearInterval(c);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return { snap, phase, error, now, retry: read };
}

/** Every event since the deploy block, then only new blocks on each refresh. */
export function useHistory(head: number | null) {
  const [hist, setHist] = useState<History | null>(null);
  const [phase, setPhase] = useState<Phase>("loading");
  const [error, setError] = useState<string | null>(null);
  const busy = useRef(false);

  useEffect(() => {
    if (head === null || busy.current) return;
    if (hist && head <= hist.toBlock) return;
    busy.current = true;
    const from = hist ? hist.toBlock + 1 : DEPLOY_BLOCK;
    (async () => {
      try {
        const h = await withFallback((rpc) => readHistoryFrom(rpc, ADDR, from, head, AbortSignal.timeout(20000)));
        const merged: History = hist
          ? {
              swaps: [...hist.swaps, ...h.swaps],
              beliefs: [...hist.beliefs, ...h.beliefs],
              claims: [...hist.claims, ...h.claims],
              funding: [...hist.funding, ...h.funding],
              initTick: hist.initTick ?? h.initTick,
              toBlock: h.toBlock,
              blockTimes: new Map(hist.blockTimes),
            }
          : h;
        const lastSwap = merged.swaps[merged.swaps.length - 1]?.block;
        const want = [lastSwap].filter((b): b is number => typeof b === "number" && !merged.blockTimes.has(b));
        if (want.length) {
          try {
            const times = await withFallback((rpc) => readBlockTimes(rpc, want, AbortSignal.timeout(8000)));
            times.forEach((v, k) => merged.blockTimes.set(k, v));
          } catch {
            /* times are a nicety; the blocks themselves are shown regardless */
          }
        }
        setHist(merged);
        setPhase("ok");
        setError(null);
      } catch (e) {
        setPhase(hist ? "ok" : "error");
        setError(e instanceof Error ? e.message : String(e));
      } finally {
        busy.current = false;
      }
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [head]);

  return { hist, phase, error };
}
