import { test } from "node:test";
import assert from "node:assert/strict";
import { decodePoolState, decodePoolStateAux, decodeBelief, decodeSwap, decodeConfig, beliefBp, gainBpPerEther, q32, tokens, noiseScaleTokens, hookTakes, type Log } from "../lib/chain.ts";

// Values read from the Sepolia deployment on 26 Nov 2026 while designing the site.
const w = (v: bigint) => BigInt.asUintN(256, v).toString(16).padStart(64, "0");
const enc = (...vs: bigint[]) => "0x" + vs.map(w).join("");

test("poolState decodes the live pool", () => {
  const s = decodePoolState(enc(-10n, 12183095n, 29177710924n, 42266684628672n, 0n, 0n, 0n));
  assert.equal(s.lastTick, -10);
  assert.equal(s.lastBlock, 12183095);
  assert.equal(q32(s.varOneX32).toFixed(2), "6.79");
  assert.equal(s.saturated, false);
  assert.equal(noiseScaleTokens(s.flowVarUnitsSq, 10n ** 12n).toFixed(1), "4.6");
});

test("poolStateAux decodes the checkpoint and the opening-price average", () => {
  // The layout since the 26 November audit: the walk envelope sits before the average.
  const a = decodePoolStateAux(enc(-10n, 12183092n, 4294967300n, 0n, 25000000n, 12n, 3n, -7n));
  assert.equal(a.envHiQ, 12);
  assert.equal(a.envLoQ, 3);
  assert.equal(a.checkpointBlock, 12183092);
  assert.equal(q32(a.varKX32).toFixed(2), "1.00");
  assert.equal(a.openTickAvgEighths, -7);
  assert.equal(a.flowAccum, 25000000n);
});

test("BeliefUpdated at block 12,183,092 carries a variance ratio of 0.041", () => {
  const l: Log = { blockNumber: "0xb9e634", transactionHash: "0xd7c9", logIndex: "0x0", topics: [], data: enc(0n, 0n, 0x0a72654cn) };
  const b = decodeBelief(l);
  assert.equal(b.block, 12183092);
  assert.equal(q32(b.vrX32).toFixed(3), "0.041");
  assert.equal(beliefBp(b.deltaX64), 0);
});

test("a swap decodes signed amounts and a negative tick", () => {
  const l: Log = { blockNumber: "0xb9e62f", transactionHash: "0x0a6a", logIndex: "0x3", topics: [], data: enc(-25n * 10n ** 18n, 24912581078332451273n, 0n, 0n, -10n, 3000n) };
  const s = decodeSwap(l);
  assert.equal(s.block, 12183087);
  assert.equal(s.amount0, -25n * 10n ** 18n);
  assert.equal(s.tick, -10);
  assert.equal(s.fee, 3000);
});

test("config decodes the shipped parameters", () => {
  const X64 = 2n ** 64n, X32 = 2n ** 32n;
  const c = decodeConfig(enc(X64 / 200n, (X32 * 99n) / 100n, (X32 * 99n) / 100n, 5n, 1n, 1n, 1n, X64 / 1000n, X64 / 100n, X64 / 1000000n, 4000n, 10n ** 12n, 100n * 10n ** 18n, X32 / 4n));
  assert.equal(Math.round(Number(2n ** 64n) / Number(c.thetaX64)), 200);
  assert.equal(c.horizonK, 5);
  assert.equal(q32(c.gainScaleX32), 0.25);
  assert.equal(Number(c.deltaMaxX64) / 2 ** 64, 0.01);
});

test("unit conversions", () => {
  assert.equal(beliefBp(2n ** 64n / 100n).toFixed(4), "100.0000");
  assert.equal(tokens(5000n * 10n ** 18n), 5000);
  assert.equal(gainBpPerEther(0n, 10n ** 12n), 0);
});

test("claim transfers net to what the hook took or paid, per transaction", () => {
  const hook = "0xb6aeb564dd04b89d2e6b5861d745ce951e2530c4";
  const t = hookTakes(
    [
      { block: 1, tx: "0xa", from: "0x0000000000000000000000000000000000000000", to: hook, id: 1n, amount: 30n },
      { block: 1, tx: "0xa", from: hook, to: "0x0000000000000000000000000000000000000000", id: 1n, amount: 10n },
      { block: 2, tx: "0xb", from: hook, to: "0x0000000000000000000000000000000000000000", id: 2n, amount: 5n },
    ],
    hook,
  );
  assert.equal([...t.get("0xa")!.values()][0], 20n);
  assert.equal([...t.get("0xb")!.values()][0], -5n);
});
