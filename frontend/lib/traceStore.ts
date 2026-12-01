// The trace a visitor draws on the hero's drum, kept in memory for the length of the visit
// so the closing instrument can show it. Nothing is stored or sent anywhere.

type Trace = { curve: number[]; quote: number[]; touched: boolean };
let current: Trace = { curve: [], quote: [], touched: false };
const listeners = new Set<(t: Trace) => void>();

export function publishTrace(curve: number[], quote: number[], touched: boolean) {
  current = { curve: curve.slice(), quote: quote.slice(), touched: current.touched || touched };
  listeners.forEach((l) => l(current));
}

export function readTrace(): Trace {
  return current;
}

export function subscribeTrace(l: (t: Trace) => void): () => void {
  listeners.add(l);
  return () => {
    listeners.delete(l);
  };
}
