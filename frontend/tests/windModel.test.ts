import { test } from "node:test";
import assert from "node:assert/strict";
import { createModel, stepBlock, seeded, scriptedFlow, openLoopGain, CAP } from "../lib/windModel.ts";

test("the open-loop gain is zero at or below a variance ratio of 4", () => {
  for (const vr of [0, 0.5, 1, 2, 3.99, 4]) assert.equal(openLoopGain(vr), 0);
  assert.ok(openLoopGain(4.5) > 0);
});

for (const seed of [1, 2, 3, 4, 5, 6]) {
  test(`seed ${seed}: gusts that cancel leave the vane at rest`, () => {
    const rng = seeded(seed);
    const m = createModel(rng);
    for (let i = 0; i < 40; i++) stepBlock(m, rng, scriptedFlow("gusts", i));
    assert.equal(m.kappa, 0);
    assert.ok(Math.abs(m.delta) < 1, `belief ${m.delta}`);
    assert.ok(m.vr < 4, `vr ${m.vr}`);
  });

  test(`seed ${seed}: a steady wind turns it, and it comes back to rest`, () => {
    const rng = seeded(seed);
    const m = createModel(rng);
    for (let i = 0; i < 10; i++) stepBlock(m, rng);
    for (let i = 0; i < 24; i++) stepBlock(m, rng, scriptedFlow("steady", i));
    assert.ok(m.kappa > 0, "gain should be on");
    assert.ok(m.vr > 4, `vr ${m.vr}`);
    assert.ok(m.delta > 40, `belief ${m.delta}`);
    for (let i = 0; i < 80; i++) stepBlock(m, rng);
    assert.ok(Math.abs(m.delta) < 2, `belief after calm ${m.delta}`);
    assert.equal(m.kappa, 0);
  });
}

test("the belief never passes its stops", () => {
  const rng = seeded(9);
  const m = createModel(rng);
  let max = 0;
  for (let i = 0; i < 400; i++) {
    stepBlock(m, rng, 1.4);
    max = Math.max(max, Math.abs(m.delta));
  }
  assert.ok(max <= CAP, `max ${max}`);
});

test("the gain is only re-read every 5 blocks", () => {
  const rng = seeded(3);
  const m = createModel(rng);
  const readings: number[] = [];
  for (let i = 0; i < 20; i++) if (stepBlock(m, rng).reading) readings.push(i);
  assert.deepEqual(readings, [4, 9, 14, 19]);
});

test("flow with the belief pays the reserve, flow against it is paid", () => {
  const rng = seeded(4);
  const m = createModel(rng);
  for (let i = 0; i < 30; i++) stepBlock(m, rng, scriptedFlow("steady", i));
  assert.ok(m.delta > 0);
  assert.ok(stepBlock(m, rng, 1, 0).take > 0);
  assert.ok(stepBlock(m, rng, -1, 0).take < 0);
});
