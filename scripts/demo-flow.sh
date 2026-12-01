#!/usr/bin/env bash
# Sends the swap flow a live VANE demo needs, against the Sepolia hook in deployments.json.
#
# VANE only acts on order flow. A fresh pool shows belief 0 and gain 0 until its estimators
# have seen a trending price: on a fork of the deployed pool the gain switched on after about
# 225 blocks of one swap per block in 20-block legs, which is about 45 minutes of Sepolia.
#
#   ./scripts/demo-flow.sh warm [blocks=260] [size=25]     trending flow before the demo
#   ./scripts/demo-flow.sh trend buy|sell [blocks=10] [size=50]   one-way flow, on stage
#   ./scripts/demo-flow.sh buy|sell [size=100]             one trade; prints what the hook did
#   ./scripts/demo-flow.sh status                          belief, gain, reserve, price
#
# Run the warm-up in the background and leave it going:
#   nohup ./scripts/demo-flow.sh warm 300 > warm.log 2>&1 &
#
# "buy" buys VANE-A (token0) with VANE-B, which pushes the price, and a positive belief, up.
# Reads DEPLOYER_PRIVATE_KEY from .env; that wallet holds the test tokens and has approved the
# swap router. Sizes are in whole tokens.
set -uo pipefail
cd "$(dirname "$0")/.."

set -a
# shellcheck disable=SC1091
[ -f .env ] && source .env >/dev/null 2>&1
set +a
[ -n "${DEPLOYER_PRIVATE_KEY:-}" ] || { echo "DEPLOYER_PRIVATE_KEY is not set" >&2; exit 1; }

RPC=${SEPOLIA_RPC:-https://ethereum-sepolia-rpc.publicnode.com}
read -r HOOK PM T0 T1 ROUTER POOL_ID FEE SPACING < <(python3 -c "
import json; d = json.load(open('deployments.json'))['11155111']
print(d['vaneHook'], d['poolManager'], d['token0'], d['token1'], d['swapRouter'], d['poolId'], d['fee'], d['tickSpacing'])")
KEY="($T0,$T1,$FEE,$SPACING,$HOOK)"
ME=$(cast wallet address --private-key "$DEPLOYER_PRIVATE_KEY")
SIG="swap((address,address,uint24,int24,address),(bool,int256,uint160),(bool,bool),bytes)"
MIN_LIMIT=4295128740
TIP=${TIP_WEI:-20000000}  # 0.02 gwei: about 0.001 test ETH over a whole warm-up
# Every swap in a flow is also broadcast here. Skipped automatically against a local fork.
if [[ "$RPC" == http://127.0.0.1* || "$RPC" == http://localhost* ]]; then EXTRA_RPCS=(); else EXTRA_RPCS=(https://1rpc.io/sepolia); fi
MAX_LIMIT=1461446703485210103287273052203988822378723970341
LAST_BLOCK=0

wei() { python3 -c "print(int(float('$1') * 10**18))"; }
bp() { python3 -c "print(f'{int(\"$1\") * 10000 / 2**64:+.3f} bp')"; }
uint() { cast call "$@" --rpc-url "$RPC" | awk '{print $1}'; }

# One swap. $1 = buy|sell, $2 = whole tokens in. Sent as soon as the previous one is mined, so
# consecutive swaps land in consecutive blocks. That matters: the hook samples price moves per
# block that traded, so a swap every other block reads as a two-block move per sample, the
# variance ratio halves, and the gain never switches on. Retries a failed send once.
swap() {
  local side=$1 amount zfo limit est out try
  amount=$(wei "$2")
  if [ "$side" = buy ]; then zfo=false; limit=$MAX_LIMIT; else zfo=true; limit=$MIN_LIMIT; fi
  # Only guards against a load-balanced RPC whose head lags the block that mined our last swap.
  while [ "$(cast block-number --rpc-url "$RPC" 2>/dev/null || echo 0)" -lt "$LAST_BLOCK" ]; do sleep 1; done
  for try in 1 2; do
    est=$(cast estimate "$ROUTER" "$SIG" "$KEY" "($zfo,-$amount,$limit)" "(false,false)" 0x --from "$ME" --rpc-url "$RPC" 2>/dev/null) || est=""
    if [ -n "$est" ]; then
      out=$(cast send "$ROUTER" "$SIG" "$KEY" "($zfo,-$amount,$limit)" "(false,false)" 0x \
        --gas-limit $((est * 3 / 2)) --private-key "$DEPLOYER_PRIVATE_KEY" --rpc-url "$RPC" 2>&1)
      if echo "$out" | grep -q '^status *1'; then
        LAST_BLOCK=$(echo "$out" | awk '/^blockNumber/{print $2}')
        TX=$(echo "$out" | awk '/^transactionHash/{print $2}')
        return 0
      fi
    fi
    sleep 4
  done
  echo "  swap failed: $side $2" >&2
  return 1
}

# Flow for the warm-up and the on-stage trend: one swap per block, fired as soon as each new block
# appears, without waiting for the previous receipt. Waiting for receipts (and re-estimating gas)
# made swaps land every one to three blocks, and a swap every other block halves the variance
# ratio the gain needs. Gas is estimated once; nonces are managed here; receipts are checked at
# the end and blocks with no swap counted. $1 = blocks, $2 = whole tokens, $3 = leg length in
# blocks (direction flips each leg), $4 = first side (buy|sell).
flow() {
  local blocks=$1 amount leg=$3 first=$4 gl nonce head now i side zfo limit tx hashes=() t
  amount=$(wei "$2")
  gl=$(cast estimate "$ROUTER" "$SIG" "$KEY" "(false,-$amount,$MAX_LIMIT)" "(false,false)" 0x --from "$ME" --rpc-url "$RPC") || { echo "estimate failed" >&2; return 1; }
  t=$(cast estimate "$ROUTER" "$SIG" "$KEY" "(true,-$amount,$MIN_LIMIT)" "(false,false)" 0x --from "$ME" --rpc-url "$RPC") || { echo "estimate failed" >&2; return 1; }
  [ "$t" -gt "$gl" ] && gl=$t
  gl=$((gl * 2))
  nonce=$(cast nonce "$ME" --block pending --rpc-url "$RPC")
  # The fee cap must cover the tip, or the node rejects the transaction: cast's default cap is
  # derived from the base fee alone. Four times today's price leaves room for base-fee rises.
  local maxfee=$(( $(cast gas-price --rpc-url "$RPC") * 4 + TIP ))
  head=$(cast block-number --rpc-url "$RPC")
  local prev="" waited=0
  for ((i = 0; i < blocks; i++)); do
    while now=$(cast block-number --rpc-url "$RPC" 2>/dev/null) && [ "$now" -le "$head" ]; do sleep 0.5; done
    head=$now
    # If the previous swap missed its block it lands in this one, so send nothing now: two swaps
    # in one block read as one double-size move and hurt the estimate more than an empty block.
    if [ -n "$prev" ] && ! [[ "$(cast receipt "$prev" blockNumber --async --rpc-url "$RPC" 2>/dev/null)" =~ ^[0-9]+$ ]]; then
      waited=$((waited + 1)); i=$((i - 1)); [ "$waited" -gt 30 ] && { echo "  swap $prev has not mined after 30 blocks" >&2; return 1; }
      continue
    fi
    waited=0
    if [ $(((i / leg) % 2)) -eq 0 ]; then side=$first; else side=$([ "$first" = buy ] && echo sell || echo buy); fi
    if [ "$side" = buy ]; then zfo=false; limit=$MAX_LIMIT; else zfo=true; limit=$MIN_LIMIT; fi
    # Signed once and handed to every RPC we know, with a small tip, so it reaches this slot's
    # proposer in time: through one RPC about one swap in ten missed its block.
    raw=$(cast mktx "$ROUTER" "$SIG" "$KEY" "($zfo,-$amount,$limit)" "(false,false)" 0x --nonce "$nonce" \
      --gas-limit "$gl" --gas-price "$maxfee" --priority-gas-price "$TIP" --private-key "$DEPLOYER_PRIVATE_KEY" --rpc-url "$RPC" 2>/dev/null) || raw=""
    tx=""
    if [ -n "$raw" ]; then
      # The main RPC synchronously, so a rejection is seen; the others in the background.
      for r in "${EXTRA_RPCS[@]}"; do (cast publish "$raw" --async --rpc-url "$r" >/dev/null 2>&1 &); done
      if err=$(cast publish "$raw" --async --rpc-url "$RPC" 2>&1); then tx=$(cast keccak "$raw"); prev=$tx
      else echo "  block $now: rejected: $(echo "$err" | tail -1 | cut -c1-120)" >&2; fi
    fi
    if [ -n "$tx" ]; then
      hashes+=("$tx"); nonce=$((nonce + 1))
    else
      echo "  block $now: send failed, skipping" >&2
      nonce=$(cast nonce "$ME" --block pending --rpc-url "$RPC")
    fi
    if [ $(((i + 1) % 10)) -eq 0 ] || [ "$i" -eq 0 ]; then printf '%4d/%d %-4s ' "$((i + 1))" "$blocks" "$side"; status; fi
  done
  # Receipts: which block each landed in, and whether it succeeded.
  local blocksSeen=() failed=0 b st h
  sleep 15
  for h in "${hashes[@]}"; do
    b=$(timeout 20 cast receipt "$h" blockNumber --async --rpc-url "$RPC" 2>/dev/null || echo "")
    st=$(timeout 20 cast receipt "$h" status --async --rpc-url "$RPC" 2>/dev/null || echo "")
    [[ "$b" =~ ^[0-9]+$ ]] || b=""
    [ -n "$b" ] && blocksSeen+=("$b")
    case "$st" in 1*|*success*) ;; *) failed=$((failed + 1)) ;; esac
  done
  python3 -c "
b = sorted(int(x) for x in '${blocksSeen[*]}'.split())
gaps = sum(max(0, y - x - 1) for x, y in zip(b, b[1:]))
doubles = len(b) - len(set(b))
print(f'sent {len(b)} swaps across blocks {b[0]}..{b[-1]}: {gaps} blocks without a swap, {doubles} blocks with two' if b else 'no swaps landed')"
  [ "$failed" -gt 0 ] && echo "  $failed swaps failed or were not found" >&2
  LAST_BLOCK=$head
  return 0
}

status() {
  local slot0 tick
  slot0=$(cast call "$PM" 'extsload(bytes32)(bytes32)' "$(cast index bytes32 "$POOL_ID" 6)" --rpc-url "$RPC")
  tick=$(python3 -c "t = (int('$slot0', 16) >> 160) & 0xFFFFFF; print(t - (1 << 24) if t >= 1 << 23 else t)")
  printf 'block %s  belief %s  gain %s  tick %s  reserve A %s B %s\n' \
    "$(cast block-number --rpc-url "$RPC")" "$(bp "$(uint "$HOOK" 'beliefOf(bytes32)(int256)' "$POOL_ID")")" \
    "$(uint "$HOOK" 'kappaOf(bytes32)(uint256)' "$POOL_ID")" "$tick" \
    "$(python3 -c "print(f'{int(\"$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T0")\") / 1e18:,.4f}')")" \
    "$(python3 -c "print(f'{int(\"$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T1")\") / 1e18:,.4f}')")"
}

cmd=${1:-status}
case "$cmd" in
  status)
    echo "hook $HOOK  pool $POOL_ID"
    status
    ;;
  warm)
    blocks=${2:-260}; size=${3:-25}
    echo "warm-up: $blocks blocks, $size tokens a block, direction flips every 20 blocks"
    status
    flow "$blocks" "$size" 20 buy
    status
    ;;
  trend)
    side=${2:?buy or sell}; blocks=${3:-10}; size=${4:-50}
    flow "$blocks" "$size" "$blocks" "$side"
    status
    ;;
  buy | sell)
    size=${2:-100}
    b0=$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T0"); b1=$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T1")
    before=$(uint "$HOOK" 'beliefOf(bytes32)(int256)' "$POOL_ID")
    swap "$cmd" "$size" || exit 1
    a0=$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T0"); a1=$(uint "$HOOK" 'reserveOf(address)(uint256)' "$T1")
    echo "$cmd $size tokens in block $LAST_BLOCK, belief before it $(bp "$before")"
    # Reserve values are ~5e21 wei, beyond bash integers, so the difference is taken in Python.
    python3 -c "
d0, d1 = $a0 - $b0, $a1 - $b1
d, sym = (d0, 'VANE-A') if d0 else (d1, 'VANE-B')
if d > 0:
    print(f'  the hook collected {d / 1e18:.6f} {sym}: the trader got less than the plain curve gives')
elif d < 0:
    print(f'  the hook paid {-d / 1e18:.6f} {sym} from its reserve: the trader got more than the plain curve gives')
else:
    print('  no offset: the belief is zero, or this swap walked no priced flow')"
    echo "  https://sepolia.etherscan.io/tx/$TX"
    status
    ;;
  *)
    sed -n '2,20p' "$0"; exit 1
    ;;
esac
