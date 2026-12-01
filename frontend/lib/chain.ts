// Reading the deployed hook from Sepolia in the visitor's browser. No backend and no
// client library: one JSON-RPC batch of eth_calls for the state, and eth_getLogs in chunks
// from the deploy block for the history, decoded by hand with selectors and topics taken
// from the contract's ABI. Kept free of imports so the decoders can be tested directly.

// Both answer a batch with permissive CORS. Checked against the alternatives: rpc.sepolia.org
// no longer serves JSON, and drpc, Tatum and Tenderly either cap free batches or send no CORS
// headers, so a browser cannot use them here.
export const RPCS = ["https://ethereum-sepolia-rpc.publicnode.com", "https://1rpc.io/sepolia"];

/** First block of the current deployment (broadcast/TestnetDeploy.s.sol/11155111/run-latest.json). */
export const DEPLOY_BLOCK = 12225534;
/** Blocks per eth_getLogs request; publicnode answers 50,000-block ranges. */
export const LOG_CHUNK = 50000;
export const REFRESH_MS = 15000;

export const SEL = {
  beliefOf: "0xdafe987f", // beliefOf(bytes32) -> int256, Q64.64
  kappaOf: "0x5852e44e", // kappaOf(bytes32) -> uint256, Q64.64 per flow unit
  reserveOf: "0x9fa77b20", // reserveOf(address) -> uint256
  poolState: "0xe0b01bac", // poolState(bytes32) -> (int24,uint32,uint64,uint64,int64,bool,bool,bool,bool,bool)
  poolStateAux: "0xd6ab9a28", // poolStateAux(bytes32) -> (int24,uint32,uint64,uint64,int64,uint16,uint16,int24)
  openTickAverageOf: "0xddb0492f", // openTickAverageOf(bytes32) -> int256, eighths of a tick
  allowlisted: "0x998a5205", // allowlisted(bytes32) -> bool
  config: "0x79502c55", // config() -> VaneConfig, 14 static words
};

export const TOPIC = {
  // PoolManager
  swap: "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f",
  initialize: "0xdd466e674ea557f56295e2d0218a125ea4b4f0f6f3307b95f85e6110838d6438",
  transfer6909: "0x1b3d7edb2e9c0b0e7c525b20aaaef0f5940d2ed71663c7d39266ecafac728859",
  // VaneHook
  beliefUpdated: "0x67c3181f7f3739c169f425b34d937b0da039fb48c6dc0358758aad2076a4a73b",
  reserveFunded: "0x7e232eb93ded8d3b8fccd19836d78c15315e76d4f1f2574caf195a6e428e8b47",
  reserveWithdrawn: "0x45aa7b36f21ca112624482ccb81aa7f14fce95aa02b837702dffcd019717532b",
};

export const TWO_32 = 2 ** 32;
export const TWO_64 = 2 ** 64;

export const pad32 = (hex: string) => hex.replace(/^0x/, "").toLowerCase().padStart(64, "0");
export const topicAddr = (a: string) => "0x" + pad32(a);

export function words(result: string): string[] {
  const body = result.replace(/^0x/, "");
  const out: string[] = [];
  for (let i = 0; i + 64 <= body.length; i += 64) out.push(body.slice(i, i + 64));
  return out;
}
export const uint = (w: string) => BigInt("0x" + w);
export const int = (w: string) => BigInt.asIntN(256, BigInt("0x" + w));

// ---------- decoded shapes ----------

export interface PoolState {
  lastTick: number;
  lastBlock: number;
  varOneX32: bigint; // ticks^2, Q32.32
  flowVarUnitsSq: bigint; // flow units^2, no fixed-point scale
  deltaX64: bigint;
  saturated: boolean;
  flowUnmeasurable: boolean;
  took0: boolean; // the hook collected currency0 earlier in lastBlock
  took1: boolean;
  subUnitSwap: boolean; // a swap since the last checkpoint measured no flow
}

export interface PoolStateAux {
  checkpointTick: number;
  checkpointBlock: number;
  varKX32: bigint;
  kappaX64: bigint;
  flowAccum: bigint;
  envHiQ: number; // how far lastBlock's priced flow walked each way, in 2^21-unit quanta
  envLoQ: number;
  openTickAvgEighths: number;
}

export interface VaneConfig {
  thetaX64: bigint;
  varLambdaX32: bigint;
  flowLambdaX32: bigint;
  horizonK: number;
  controllerGainX32: bigint;
  controllerLeakX32: bigint;
  controllerDeadbandX32: bigint;
  kappaMaxX64: bigint;
  deltaMaxX64: bigint;
  deltaDustX64: bigint;
  maxTickDelta: number;
  flowUnit: bigint;
  reserveTargetDefault: bigint;
  gainScaleX32: bigint;
}

export interface Snapshot {
  head: number;
  belief: bigint;
  kappa: bigint;
  reserve0: bigint;
  reserve1: bigint;
  state: PoolState;
  aux: PoolStateAux;
  openTickAvgEighths: number;
  allowlisted: boolean;
  config: VaneConfig;
  readAt: number; // ms since epoch, when the read returned
  rpc: string;
}

export function decodePoolState(result: string): PoolState {
  const w = words(result);
  return {
    lastTick: Number(int(w[0])),
    lastBlock: Number(uint(w[1])),
    varOneX32: uint(w[2]),
    flowVarUnitsSq: uint(w[3]),
    deltaX64: int(w[4]),
    saturated: uint(w[5]) !== 0n,
    flowUnmeasurable: uint(w[6]) !== 0n,
    took0: uint(w[7] ?? "0") !== 0n,
    took1: uint(w[8] ?? "0") !== 0n,
    subUnitSwap: uint(w[9] ?? "0") !== 0n,
  };
}

export function decodePoolStateAux(result: string): PoolStateAux {
  const w = words(result);
  return {
    checkpointTick: Number(int(w[0])),
    checkpointBlock: Number(uint(w[1])),
    varKX32: uint(w[2]),
    kappaX64: uint(w[3]),
    flowAccum: int(w[4]),
    envHiQ: Number(uint(w[5])),
    envLoQ: Number(uint(w[6])),
    openTickAvgEighths: Number(int(w[7])),
  };
}

export function decodeConfig(result: string): VaneConfig {
  const w = words(result);
  return {
    thetaX64: uint(w[0]),
    varLambdaX32: uint(w[1]),
    flowLambdaX32: uint(w[2]),
    horizonK: Number(uint(w[3])),
    controllerGainX32: uint(w[4]),
    controllerLeakX32: uint(w[5]),
    controllerDeadbandX32: uint(w[6]),
    kappaMaxX64: uint(w[7]),
    deltaMaxX64: uint(w[8]),
    deltaDustX64: uint(w[9]),
    maxTickDelta: Number(int(w[10])),
    flowUnit: uint(w[11]),
    reserveTargetDefault: uint(w[12]),
    gainScaleX32: uint(w[13]),
  };
}

// ---------- unit conversions ----------

/** The belief is a log-price offset in Q64.64; one basis point is 1e-4. */
export const beliefBp = (x64: bigint) => (Number(x64) / TWO_64) * 1e4;
/** A log-price offset in ticks: 1 tick = ln(1.0001). */
export const beliefTicks = (x64: bigint) => Number(x64) / TWO_64 / Math.log(1.0001);
/** kappa is Q64.64 belief per flow unit; shown as bp of belief per 1 ether of net flow. */
export const gainBpPerEther = (k: bigint, flowUnit: bigint) =>
  (Number(k) / TWO_64) * (1e18 / Number(flowUnit)) * 1e4;
export const q32 = (x: bigint) => Number(x) / TWO_32;
export const tokens = (wei: bigint) => Number(wei / 10n ** 12n) / 1e6;
/** Route A noise scale: U = sqrt(E[y^2] / 2), in flow units, converted to tokens of token1. */
export const noiseScaleTokens = (flowVarUnitsSq: bigint, flowUnit: bigint) =>
  (Math.sqrt(Number(flowVarUnitsSq) / 2) * Number(flowUnit)) / 1e18;

// ---------- events ----------

export interface Log {
  blockNumber: string;
  transactionHash: string;
  logIndex: string;
  topics: string[];
  data: string;
}

export interface SwapEvent {
  block: number;
  tx: string;
  logIndex: number;
  amount0: bigint; // swapper's delta: negative = paid into the pool
  amount1: bigint;
  tick: number;
  fee: number;
}

export interface BeliefEvent {
  block: number;
  tx: string;
  deltaX64: bigint;
  kappaX64: bigint;
  vrX32: bigint;
}

export interface ClaimEvent {
  block: number;
  tx: string;
  from: string;
  to: string;
  id: bigint; // uint256(uint160(currency))
  amount: bigint;
}

export interface FundingEvent {
  block: number;
  currency: string;
  amount: bigint;
  withdrawn: boolean;
}

export function decodeSwap(l: Log): SwapEvent {
  const w = words(l.data);
  return {
    block: Number(BigInt(l.blockNumber)),
    tx: l.transactionHash,
    logIndex: Number(BigInt(l.logIndex)),
    amount0: BigInt.asIntN(128, uint(w[0])),
    amount1: BigInt.asIntN(128, uint(w[1])),
    tick: Number(BigInt.asIntN(24, uint(w[4]))),
    fee: Number(uint(w[5])),
  };
}

export function decodeBelief(l: Log): BeliefEvent {
  const w = words(l.data);
  return { block: Number(BigInt(l.blockNumber)), tx: l.transactionHash, deltaX64: int(w[0]), kappaX64: uint(w[1]), vrX32: uint(w[2]) };
}

export function decodeClaim(l: Log): ClaimEvent {
  const w = words(l.data);
  return {
    block: Number(BigInt(l.blockNumber)),
    tx: l.transactionHash,
    from: "0x" + l.topics[1].slice(26),
    to: "0x" + l.topics[2].slice(26),
    id: BigInt(l.topics[3]),
    amount: uint(w[1]),
  };
}

export function decodeFunding(l: Log, withdrawn: boolean): FundingEvent {
  return { block: Number(BigInt(l.blockNumber)), currency: "0x" + l.topics[1].slice(26), amount: uint(words(l.data)[0]), withdrawn };
}

/** The pool's tick at initialisation, from the PoolManager's Initialize event. */
export function decodeInitializeTick(l: Log): number {
  const w = words(l.data);
  return Number(BigInt.asIntN(24, uint(w[4])));
}

/**
 * What the hook took (+) or paid (−) in each transaction, per currency, from the ERC-6909
 * claim transfers that touch the hook: a mint to the hook is a collection, a burn from the
 * hook a payout.
 */
export function hookTakes(claims: ClaimEvent[], hook: string): Map<string, Map<string, bigint>> {
  const h = hook.toLowerCase();
  const byTx = new Map<string, Map<string, bigint>>();
  for (const c of claims) {
    const sign = c.to.toLowerCase() === h ? 1n : c.from.toLowerCase() === h ? -1n : 0n;
    if (!sign) continue;
    const cur = "0x" + c.id.toString(16).padStart(40, "0");
    if (!byTx.has(c.tx)) byTx.set(c.tx, new Map());
    const m = byTx.get(c.tx)!;
    m.set(cur, (m.get(cur) ?? 0n) + sign * c.amount);
  }
  return byTx;
}

// ---------- transport ----------

type RpcReq = { jsonrpc: "2.0"; id: number; method: string; params: unknown[] };
type RpcRes = { id: number; result?: unknown; error?: { message?: string } };

async function post(rpc: string, body: RpcReq | RpcReq[], signal?: AbortSignal): Promise<RpcRes | RpcRes[]> {
  const res = await fetch(rpc, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
    cache: "no-store",
    signal,
  });
  if (!res.ok) throw new Error(`${rpc}: HTTP ${res.status}`);
  return res.json();
}

export interface Addresses {
  hook: string;
  poolManager: string;
  poolId: string;
  token0: string;
  token1: string;
}

export async function readSnapshotFrom(rpc: string, a: Addresses, signal?: AbortSignal): Promise<Snapshot> {
  const call = (id: number, data: string): RpcReq => ({ jsonrpc: "2.0", id, method: "eth_call", params: [{ to: a.hook, data }, "latest"] });
  const pid = pad32(a.poolId);
  const batch: RpcReq[] = [
    { jsonrpc: "2.0", id: 0, method: "eth_blockNumber", params: [] },
    call(1, SEL.beliefOf + pid),
    call(2, SEL.kappaOf + pid),
    call(3, SEL.reserveOf + pad32(a.token0)),
    call(4, SEL.reserveOf + pad32(a.token1)),
    call(5, SEL.poolState + pid),
    call(6, SEL.poolStateAux + pid),
    call(7, SEL.openTickAverageOf + pid),
    call(8, SEL.allowlisted + pid),
    call(9, SEL.config),
  ];
  const body = await post(rpc, batch, signal);
  if (!Array.isArray(body)) throw new Error(`${rpc}: batch not supported`);
  const byId = new Map(body.map((r) => [r.id, r]));
  const get = (i: number): string => {
    const r = byId.get(i);
    if (!r || r.error || typeof r.result !== "string" || r.result === "0x") throw new Error(`${rpc}: call ${i} failed`);
    return r.result;
  };
  return {
    head: Number(BigInt(get(0))),
    belief: int(words(get(1))[0]),
    kappa: uint(words(get(2))[0]),
    reserve0: uint(words(get(3))[0]),
    reserve1: uint(words(get(4))[0]),
    state: decodePoolState(get(5)),
    aux: decodePoolStateAux(get(6)),
    openTickAvgEighths: Number(int(words(get(7))[0])),
    allowlisted: uint(words(get(8))[0]) !== 0n,
    config: decodeConfig(get(9)),
    readAt: Date.now(),
    rpc,
  };
}

/** Tries each endpoint in turn; throws the last error if all fail. */
export async function withFallback<T>(fn: (rpc: string) => Promise<T>): Promise<T> {
  let last: unknown = new Error("no endpoint");
  for (const rpc of RPCS) {
    try {
      return await fn(rpc);
    } catch (e) {
      last = e;
    }
  }
  throw last;
}

export interface History {
  swaps: SwapEvent[];
  beliefs: BeliefEvent[];
  claims: ClaimEvent[];
  funding: FundingEvent[];
  initTick: number | null;
  toBlock: number;
  blockTimes: Map<number, number>; // block -> unix seconds, for the blocks we show times for
}

/** Reads every event the dashboard shows between fromBlock and toBlock, in chunks. */
export async function readHistoryFrom(rpc: string, a: Addresses, fromBlock: number, toBlock: number, signal?: AbortSignal): Promise<History> {
  const h: History = { swaps: [], beliefs: [], claims: [], funding: [], initTick: null, toBlock, blockTimes: new Map() };
  const pid = "0x" + pad32(a.poolId);
  const hookT = topicAddr(a.hook);
  for (let start = fromBlock; start <= toBlock; start += LOG_CHUNK) {
    const end = Math.min(toBlock, start + LOG_CHUNK - 1);
    const range = { fromBlock: "0x" + start.toString(16), toBlock: "0x" + end.toString(16) };
    const reqs: RpcReq[] = [
      { jsonrpc: "2.0", id: 1, method: "eth_getLogs", params: [{ ...range, address: a.poolManager, topics: [TOPIC.swap, pid] }] },
      { jsonrpc: "2.0", id: 2, method: "eth_getLogs", params: [{ ...range, address: a.hook, topics: [TOPIC.beliefUpdated, pid] }] },
      { jsonrpc: "2.0", id: 3, method: "eth_getLogs", params: [{ ...range, address: a.poolManager, topics: [TOPIC.transfer6909, hookT] }] },
      { jsonrpc: "2.0", id: 4, method: "eth_getLogs", params: [{ ...range, address: a.poolManager, topics: [TOPIC.transfer6909, null, hookT] }] },
      { jsonrpc: "2.0", id: 5, method: "eth_getLogs", params: [{ ...range, address: a.hook, topics: [[TOPIC.reserveFunded, TOPIC.reserveWithdrawn]] }] },
      { jsonrpc: "2.0", id: 6, method: "eth_getLogs", params: [{ ...range, address: a.poolManager, topics: [TOPIC.initialize, pid] }] },
    ];
    const body = await post(rpc, reqs, signal);
    if (!Array.isArray(body)) throw new Error(`${rpc}: batch not supported`);
    const byId = new Map(body.map((r) => [r.id, r]));
    const logs = (i: number): Log[] => {
      const r = byId.get(i);
      if (!r || r.error || !Array.isArray(r.result)) throw new Error(`${rpc}: logs ${i} failed${r?.error?.message ? ": " + r.error.message : ""}`);
      return r.result as Log[];
    };
    h.swaps.push(...logs(1).map(decodeSwap));
    h.beliefs.push(...logs(2).map(decodeBelief));
    const seen = new Set<string>();
    for (const l of [...logs(3), ...logs(4)]) {
      const k = l.transactionHash + l.logIndex;
      if (!seen.has(k)) {
        seen.add(k);
        h.claims.push(decodeClaim(l));
      }
    }
    h.funding.push(...logs(5).map((l) => decodeFunding(l, l.topics[0] === TOPIC.reserveWithdrawn)));
    const init = logs(6);
    if (init.length) h.initTick = decodeInitializeTick(init[0]);
  }
  h.swaps.sort((x, y) => x.block - y.block || x.logIndex - y.logIndex);
  h.beliefs.sort((x, y) => x.block - y.block);
  return h;
}

export async function readBlockTimes(rpc: string, blocks: number[], signal?: AbortSignal): Promise<Map<number, number>> {
  const out = new Map<number, number>();
  if (!blocks.length) return out;
  const reqs: RpcReq[] = blocks.map((b, i) => ({ jsonrpc: "2.0", id: i, method: "eth_getBlockByNumber", params: ["0x" + b.toString(16), false] }));
  const body = await post(rpc, reqs, signal);
  if (!Array.isArray(body)) return out;
  for (const r of body) {
    const res = r.result as { timestamp?: string } | undefined;
    if (res?.timestamp) out.set(blocks[r.id], Number(BigInt(res.timestamp)));
  }
  return out;
}
