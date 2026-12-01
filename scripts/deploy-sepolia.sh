#!/usr/bin/env bash
# Deploys and configures the VANE hook on Sepolia, verifies it, and points the site at it.
#
#   ./scripts/deploy-sepolia.sh                      # from the repository root
#   VANE_SALT=0x... ./scripts/deploy-sepolia.sh      # resume a run that stopped part-way
#
# Every transaction is sent with a gas limit from the node's own eth_estimateGas, because
# forge's estimates are far too low on Sepolia (it charges ~1,540 gas per byte of deployed
# code, so the hook takes ~38M gas, and even allowPool ran out at forge's estimate). Every
# step checks the chain first and is skipped if it already happened, so rerunning with the
# printed VANE_SALT finishes a run that stopped part-way without repeating anything.
#
# Reads DEPLOYER_PRIVATE_KEY and ETHERSCAN_API_KEY from .env. The deployer becomes the owner.
# Reuses the Sepolia test tokens and test routers unless TOKEN0/TOKEN1/SWAP_ROUTER/
# LIQUIDITY_ROUTER say otherwise; the deployer must hold enough of both tokens.
set -euo pipefail
cd "$(dirname "$0")/.."

set -a
# shellcheck disable=SC1091
[ -f .env ] && source .env >/dev/null 2>&1
set +a

RPC=${SEPOLIA_RPC:-https://ethereum-sepolia-rpc.publicnode.com}
CHAIN_ID=11155111
POOL_MANAGER=${POOL_MANAGER_SEPOLIA:-0xE03A1074c86CFeDd5C142C4F04F1a1536e203543}
TOKEN0=${TOKEN0:-0x6010599B60CcF158066067653BC673b2980C05B6}
TOKEN1=${TOKEN1:-0xAc42C79DcBfd9e4DcFa800a4bf9cc75dA154BD2f}
SWAP_ROUTER=${SWAP_ROUTER:-0xec1357f460e8856e7fa5A62Df00D368bb608Fd12}
LIQUIDITY_ROUTER=${LIQUIDITY_ROUTER:-0x50796c73eF889794488b5B85bEFB86B1D93f0D88}
FEE=${POOL_FEE:-3000}
SPACING=${TICK_SPACING:-60}
LIQUIDITY=${LIVE_LIQUIDITY:-50000000000000000000000}   # 50,000 in ±60,000 ticks
RESERVE=${LIVE_RESERVE:-5000000000000000000000}        # 5,000 of each token
CREATE2_DEPLOYER=0x4e59b44847b379578588920ca78fbf26c0b4956c
FLAGS=38c4          # beforeInitialize, afterInitialize, beforeAddLiquidity, beforeSwap, afterSwap, afterSwapReturnDelta
SQRT_PRICE_1_1=79228162514264337593543950336
MIN_SQRT_LIMIT=4295128740
SKIP_VERIFY=${SKIP_VERIFY:-0}
WRITE_FILES=${WRITE_FILES:-1}

die() { echo "error: $*" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }

[ -n "${DEPLOYER_PRIVATE_KEY:-}" ] || die "DEPLOYER_PRIVATE_KEY is not set (put it in .env)"
ME=$(cast wallet address --private-key "$DEPLOYER_PRIVATE_KEY")

say "Preflight"
[ "$(cast chain-id --rpc-url "$RPC")" = "$CHAIN_ID" ] || die "$RPC is not Sepolia"
echo "deployer  $ME"
BAL=$(cast balance "$ME" --rpc-url "$RPC")
GP=$(cast gas-price --rpc-url "$RPC")
NEED=$(python3 -c "print(45_000_000 * $GP * 3 // 2)")   # the whole run is ~38.5M gas
echo "balance   $(cast from-wei "$BAL") ETH, gas price $GP wei, budget for this run ~$(cast from-wei "$NEED") ETH"
python3 -c "import sys; sys.exit(0 if $BAL >= $NEED else 1)" || die "not enough Sepolia ETH for this run at the current gas price"
for t in "$TOKEN0" "$TOKEN1"; do
  have=$(cast call "$t" 'balanceOf(address)(uint256)' "$ME" --rpc-url "$RPC" | cut -d' ' -f1)
  python3 -c "import sys; sys.exit(0 if $have >= $LIQUIDITY + $RESERVE else 1)" || die "deployer holds too little of $t"
done
python3 -c "import sys; sys.exit(0 if int('$TOKEN0', 16) < int('$TOKEN1', 16) else 1)" || die "TOKEN0 must sort below TOKEN1"

# Sends a transaction with the node's estimate plus headroom; prints status and hash.
send() {
  local label=$1 headroom=$2; shift 2
  local est out
  est=$(cast estimate "$@" --from "$ME" --rpc-url "$RPC") || die "estimate failed: $label"
  out=$(cast send "$@" --gas-limit $((est * headroom / 10)) --private-key "$DEPLOYER_PRIVATE_KEY" --rpc-url "$RPC" 2>&1) \
    || { echo "$out" | grep -viE "private" | tail -5 >&2; die "send failed: $label"; }
  echo "$out" | grep -q '^status *1' || { echo "$out" | grep -vi private >&2; die "reverted: $label"; }
  printf '  ok  %-40s %s\n' "$label" "$(echo "$out" | awk '/^transactionHash/{print $2}')"
  LAST_BLOCK=$(echo "$out" | awk '/^blockNumber/{print $2}')
}

say "Build"
forge build --skip test --skip script >/dev/null 2>&1 || die "forge build failed"
ARGS=$(HOOK_OWNER=$ME POOL_MANAGER=$POOL_MANAGER forge script script/PrintCtorArgs.s.sol 2>/dev/null \
  | grep -A1 "constructor args" | tail -1 | tr -d ' ')
CODE=$(forge inspect src/VaneHook.sol:VaneHook bytecode)
INIT=${CODE}${ARGS#0x}
HASH=$(cast keccak "$INIT")
echo "init code hash $HASH"

say "Hook"
if [ -n "${VANE_SALT:-}" ]; then
  SALT=$VANE_SALT
else
  SALT=$(cast create2 --ends-with "$FLAGS" --init-code-hash "$HASH" --deployer "$CREATE2_DEPLOYER" | awk '/^Salt:/{print $2}')
fi
HOOK=$(cast compute-address --salt "$SALT" --init-code-hash "$HASH" "$CREATE2_DEPLOYER" | awk '{print $NF}')
[ "$(printf '%04x' $((0x${HOOK: -4} & 0x3FFF)))" = "$FLAGS" ] || die "mined address $HOOK does not carry flags 0x$FLAGS"
echo "salt      $SALT   (rerun with VANE_SALT=$SALT to resume)"
echo "address   $HOOK"
DEPLOY_BLOCK=${DEPLOY_BLOCK:-}
if [ "$(cast codesize "$HOOK" --rpc-url "$RPC")" = "0" ]; then
  # 1.1x, not more: a 1.2x limit (45.7M) was refused by the node on 1 December while 1.1x
  # (41.9M) went through with the same data, as it had on 28 November.
  send "create the hook" 11 "$CREATE2_DEPLOYER" "0x${SALT#0x}${INIT#0x}"
  DEPLOY_BLOCK=$LAST_BLOCK
else
  echo "  --  already deployed, reusing it (the address commits to this exact code and owner)"
fi
[ "$(cast codesize "$HOOK" --rpc-url "$RPC")" != "0" ] || die "no code at $HOOK"
[ "$(cast call "$HOOK" 'owner()(address)' --rpc-url "$RPC")" = "$ME" ] || die "owner is not the deployer"

KEY="($TOKEN0,$TOKEN1,$FEE,$SPACING,$HOOK)"
POOL_ID=$(cast keccak "$(cast abi-encode 'f(address,address,uint24,int24,address)' "$TOKEN0" "$TOKEN1" "$FEE" "$SPACING" "$HOOK")")

say "Pool $POOL_ID"
if [ "$(cast call "$HOOK" 'allowlisted(bytes32)(bool)' "$POOL_ID" --rpc-url "$RPC")" = "true" ]; then
  echo "  --  already allowlisted"
else
  send "allowPool" 15 "$HOOK" "allowPool((address,address,uint24,int24,address))" "$KEY"
fi
SLOT0=$(cast call "$POOL_MANAGER" 'extsload(bytes32)(bytes32)' "$(cast index bytes32 "$POOL_ID" 6)" --rpc-url "$RPC")
if [ "$SLOT0" != "0x0000000000000000000000000000000000000000000000000000000000000000" ]; then
  echo "  --  already initialized"
else
  send "initialize at 1:1 (owner only)" 15 "$POOL_MANAGER" \
    "initialize((address,address,uint24,int24,address),uint160)" "$KEY" "$SQRT_PRICE_1_1"
fi
# The pool's state sits at keccak(id, 6) in the PoolManager; in-range liquidity is three slots on.
STATE_SLOT=$(cast index bytes32 "$POOL_ID" 6)
SLOT0=$(cast call "$POOL_MANAGER" 'extsload(bytes32)(bytes32)' "$STATE_SLOT" --rpc-url "$RPC")
LIQ_SLOT=$(python3 -c "print('0x%064x' % (int('$STATE_SLOT', 16) + 3))")
POOL_LIQ=$(cast call "$POOL_MANAGER" 'extsload(bytes32)(bytes32)' "$LIQ_SLOT" --rpc-url "$RPC")
if [ "$(python3 -c "print(int('$POOL_LIQ', 16) & ((1 << 128) - 1))")" != "0" ]; then
  echo "  --  already has liquidity"
else
  for t in "$TOKEN0" "$TOKEN1"; do
    a=$(cast call "$t" 'allowance(address,address)(uint256)' "$ME" "$LIQUIDITY_ROUTER" --rpc-url "$RPC" | cut -d' ' -f1)
    python3 -c "import sys; sys.exit(0 if $a >= $LIQUIDITY else 1)" \
      || send "approve the liquidity router" 15 "$t" "approve(address,uint256)" "$LIQUIDITY_ROUTER" "$LIQUIDITY"
  done
  send "add liquidity" 15 "$LIQUIDITY_ROUTER" \
    "modifyLiquidity((address,address,uint24,int24,address),(int24,int24,int256,bytes32),bytes)" "$KEY" \
    "(-60000,60000,$LIQUIDITY,0x0000000000000000000000000000000000000000000000000000000000000000)" 0x
fi

say "Reserve"
for t in "$TOKEN0" "$TOKEN1"; do
  have=$(cast call "$HOOK" 'reserveOf(address)(uint256)' "$t" --rpc-url "$RPC" | cut -d' ' -f1)
  short=$(python3 -c "print(max(0, $RESERVE - $have))")
  if [ "$short" = "0" ]; then echo "  --  $t already funded"; continue; fi
  send "approve the hook" 15 "$t" "approve(address,uint256)" "$HOOK" "$short"
  send "fund the reserve" 15 "$HOOK" "fundReserve(address,uint256)" "$t" "$short"
done

say "Smoke swap"
for t in "$TOKEN0" "$TOKEN1"; do
  a=$(cast call "$t" 'allowance(address,address)(uint256)' "$ME" "$SWAP_ROUTER" --rpc-url "$RPC" | cut -d' ' -f1)
  python3 -c "import sys; sys.exit(0 if $a >= 10**18 else 1)" \
    || send "approve the swap router" 15 "$t" "approve(address,uint256)" "$SWAP_ROUTER" 1000000000000000000000
done
send "swap 1 token0 -> token1" 15 "$SWAP_ROUTER" \
  "swap((address,address,uint24,int24,address),(bool,int256,uint160),(bool,bool),bytes)" "$KEY" \
  "(true,-1000000000000000000,$MIN_SQRT_LIMIT)" "(false,false)" 0x

if [ -z "$DEPLOY_BLOCK" ]; then
  # Reused hook: keep the recorded block if it is this hook's, else search back for its creation.
  DEPLOY_BLOCK=$(python3 -c "
import json
d = json.load(open('deployments.json')).get('$CHAIN_ID', {})
print(d.get('deployBlock', '') if d.get('vaneHook', '').lower() == '$HOOK'.lower() else '')")
  [ -n "$DEPLOY_BLOCK" ] || die "hook was reused but its deploy block is unknown; rerun with DEPLOY_BLOCK=<block it was created in>"
fi

if [ "$SKIP_VERIFY" != "1" ]; then
  say "Verify"
  if [ -n "${ETHERSCAN_API_KEY:-}" ]; then
    forge verify-contract "$HOOK" src/VaneHook.sol:VaneHook --chain sepolia --constructor-args "$ARGS" \
      --etherscan-api-key "$ETHERSCAN_API_KEY" --watch --retries 20 --delay 15 2>&1 \
      | grep -iE "verified|pass|already|fail|error" | grep -viE "api.?key" | tail -2 || true
  else
    echo "  --  ETHERSCAN_API_KEY not set, skipping Etherscan"
  fi
  forge verify-contract "$HOOK" src/VaneHook.sol:VaneHook --chain sepolia --constructor-args "$ARGS" \
    --verifier sourcify 2>&1 | grep -iE "verified|already|fail|error" | tail -1 || true
  echo "  Etherscan can sit 'Pending in queue' for a while; https://sepolia.etherscan.io/address/$HOOK#code"
fi

if [ "$WRITE_FILES" = "1" ]; then
  say "Point the site at it"
  COMMIT=$( [ -z "$(git status --porcelain -- src script)" ] && git rev-parse --short HEAD 2>/dev/null || echo "")
  python3 - "$HOOK" "$POOL_ID" "$DEPLOY_BLOCK" "$COMMIT" <<PY
import json, sys
hook, pid, block, commit = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
try:
    d = json.load(open("deployments.json"))
except FileNotFoundError:
    d = {}
d["$CHAIN_ID"] = {
    "network": "sepolia", "poolManager": "$POOL_MANAGER", "vaneHook": hook,
    "token0": "$TOKEN0", "token1": "$TOKEN1",
    "swapRouter": "$SWAP_ROUTER", "liquidityRouter": "$LIQUIDITY_ROUTER",
    "poolId": pid, "hookFlags": 0x$FLAGS, "fee": $FEE, "tickSpacing": $SPACING,
    "flowUnit": "1000000000000", "liquidity": "$LIQUIDITY", "reserve": "$RESERVE",
    "commit": commit, "deployBlock": block,
}
json.dump(d, open("deployments.json", "w"), indent=2)
open("deployments.json", "a").write("\n")
PY
  sed -i.bak -E "s/^export const DEPLOY_BLOCK = [0-9]+;/export const DEPLOY_BLOCK = $DEPLOY_BLOCK;/" frontend/lib/chain.ts \
    && rm -f frontend/lib/chain.ts.bak
  chmod u+w frontend/generated/deployments.json 2>/dev/null || true
  (cd frontend && node scripts/sync-deployments.mjs >/dev/null)
  echo "  ok  deployments.json, frontend/generated/deployments.json, DEPLOY_BLOCK=$DEPLOY_BLOCK"
fi

say "Done"
cat <<EOF
hook          $HOOK
pool id       $POOL_ID
deploy block  $DEPLOY_BLOCK
allowlisted   $(cast call "$HOOK" 'allowlisted(bytes32)(bool)' "$POOL_ID" --rpc-url "$RPC")
reserve       $(cast call "$HOOK" 'reserveOf(address)(uint256)' "$TOKEN0" --rpc-url "$RPC" | cut -d' ' -f1) / $(cast call "$HOOK" 'reserveOf(address)(uint256)' "$TOKEN1" --rpc-url "$RPC" | cut -d' ' -f1)
EOF
