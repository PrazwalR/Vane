# frontend

The project site: four static views built with Next.js, and a few client components that
read the deployed hook from Sepolia in the visitor's browser. No backend.

```
pnpm install
pnpm dev        # http://localhost:3000
pnpm build      # static pages; prebuild syncs deployments.json and the simulator results
pnpm test       # node --test: the wind model, walk pricing, simulator reductions, decoders
pnpm typecheck
```

## Views

| Route | What it is |
|---|---|
| `/` | Overview. The hero instrument (illustrative, interactive), a strip of live readings, Acts I–VII, and the vane at rest. |
| `/live` | The instrument on the real chain: status, the live vane, the calm state, price path, readings, swaps, estimator, parameters, contracts. Read-only, no wallet. |
| `/simulation` | The laboratory over the 306 calibration replays plus the six shipped momentum-0.8 runs. |
| `/docs` | The research write-up, restyled, content kept. |

## Where the numbers come from

Nothing on the site is typed by hand except the gas table (copied from the README's, with
its source named on the page) and the code excerpts in `lib/excerpts.ts` (copied unedited
from `src/`).

- `generated/deployments.json` is copied from `deployments.json` at the repository root by
  `scripts/sync-deployments.mjs` before every build. Committed, so a deploy that uploads only
  this directory still has it.
- `generated/status.json` is written by `scripts/collect-status.sh` at the repository root.
  CI fails if the committed copy drifts from the toolchain.
- `generated/sim.json` is built from `sim/results/*.jsonl` by `scripts/sync-sim.mjs`: every
  replay of the calibration grid, reduced to the fields the site shows. Committed for the
  same reason. `lib/simData.ts` takes means and counts over it and nothing else; the one
  momentum-0.95 run that left the liquidity band is excluded from every mean, as in the README.
- `lib/chain.ts` reads the hook: one JSON-RPC batch of ten eth_calls (belief, gain, both
  reserves, poolState, poolStateAux, the opening-price average, allowlisted, config) every
  15 s, and eth_getLogs in 50,000-block chunks from the deploy block for Swap, BeliefUpdated,
  ERC-6909 Transfer, ReserveFunded/Withdrawn and Initialize. publicnode first, 1rpc as
  fallback; both accept batches and send permissive CORS.

## Three states for every live value

Read (verdigris, with "read N s ago"), nothing to read yet (a dash and the reason), and
unreadable (hatched, "unread · not zero", the vane drawn as a dashed outline). Zero is never
shown for a value that could not be fetched.

## Labels

Every number carries its kind: measured (solid circle; verdigris only when read live from
the chain), simulation (outlined square, with the run count), illustrative (dashed diamond),
worked example (outlined triangle).

## The hero model

`lib/windModel.ts` is a picture of the mechanism, not the mechanism, and says what it
simplifies. It keeps the order of `_advanceBlock` (net the block's flow, commit the walk,
then decay), re-reads the gain every 5 blocks, keeps the gain at zero unless √VR > 2, and
revises the belief down when the gain falls. The decay is shown ten times faster than the
shipped 1/200 per block. `tests/windModel.test.ts` checks that cancelling flow leaves the
vane at rest and a steady wind turns it, across six seeds.

## Fonts

Newsreader, Instrument Sans and IBM Plex Mono, all SIL Open Font License, self-hosted from
Fontsource packages so the site makes no third-party font request.

## Notes

- Values are fixed point. The belief and kappa are Q64.64; variances and EWMA decays are
  Q32.32. A variance ratio of zero means "no signal", not mean reversion, and is shown as a dash.
- The slow opening-price average has no history on chain, so the Live view shows today's value only.
- `app/opengraph-image.png` is the title card; `public/brand/vane-mark.svg` is the vector master
  of the mark, redrawn from `vane-mark.png`.
