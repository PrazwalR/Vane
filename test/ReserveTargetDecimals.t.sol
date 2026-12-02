// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";

/// The default reserve target (100e18 wei, VaneParameters.reserveTargetDefault) is compared
/// against the reserve in raw wei of whatever currency pays out. For a 6-decimal currency
/// it means 100 trillion tokens, so any realistic reserve is "below target" and every
/// payout in that currency is scaled by reserve / 1e20 -- i.e. to zero -- while
/// collections in the same currency continue at full size.
/// The default reserve target was 100e18 raw wei whatever the currency's decimals, so in a
/// six-decimal currency it meant 10^14 tokens and every payout was scaled to nothing. Unset
/// targets now take the currency's decimals at allowPool. The audit's reproduction (TOK-2),
/// inverted.
contract ReserveTargetDecimalsTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;

    VaneHookHarness internal hook;
    PoolKey internal pk;
    MockERC20 internal usdc; // 6 decimals, currency0
    MockERC20 internal weth; // 18 decimals, currency1

    int256 internal constant DELTA_MAX = int256(uint256(1 << 64)) / 100;
    // 1 WETH = 3000 USDC: raw price of currency0 in currency1 = 1e18 / 3e9 = 3.33e8,
    // ln(3.33e8)/ln(1.0001) ~ 196,256. Rounded to the 60 spacing.
    int24 internal constant TICK = 196_260;

    uint256 internal constant USDC_RESERVE = 1_000_000e6; // one million USDC

    function setUp() public {
        deployFreshManagerAndRouters();

        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 6);
        while (address(usdc) > address(weth)) usdc = new MockERC20("USD Coin", "USDC", 6);

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0x70C2 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);

        pk = PoolKey(Currency.wrap(address(usdc)), Currency.wrap(address(weth)), 3000, 60, IHooks(hookAddr));
        hook.allowPool(pk);
        manager.initialize(pk, TickMath.getSqrtPriceAtTick(TICK));

        usdc.mint(address(this), 1e30);
        weth.mint(address(this), 1e30);
        usdc.approve(address(modifyLiquidityRouter), type(uint256).max);
        weth.approve(address(modifyLiquidityRouter), type(uint256).max);
        usdc.approve(address(swapRouter), type(uint256).max);
        weth.approve(address(swapRouter), type(uint256).max);
        usdc.approve(address(hook), type(uint256).max);
        weth.approve(address(hook), type(uint256).max);

        modifyLiquidityRouter.modifyLiquidity(pk, ModifyLiquidityParams(TICK - 6000, TICK + 6000, 1e18, 0), "");

        // A reserve worth $1M in USDC, and 100 WETH (exactly the default target) in WETH.
        hook.fundReserve(pk.currency0, USDC_RESERVE);
        hook.fundReserve(pk.currency1, 100e18);
    }

    /// Buy USDC with 10 WETH, exact input. The unspecified (output) currency is USDC, so a
    /// negative belief makes the hook PAY extra USDC.
    function _buyUsdc() internal {
        swapRouter.swap(
            pk,
            SwapParams({zeroForOne: false, amountSpecified: -10e18, sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _countScaled() internal returns (uint256 n, uint256 num, uint256 den) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("BeliefScaled(bytes32,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == sig) {
                n++;
                (num, den) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
    }

    /// With the shipped default target the $1M USDC reserve pays nothing.
    function test_ASixDecimalReserveIsPaidAtTheDefaultTarget() public {
        uint256 target = hook.targetFor(pk, pk.currency0);
        assertGe(target, 100e6, "the default, 100 tokens, in the currency's own decimals");
        assertLe(target, uint256(100e6) + uint256(100e6) / 65_536 + 1, "stored to within one part in 65,536");

        hook.setBelief(pk, -DELTA_MAX);
        uint256 before = hook.reserveOf(pk.currency0);

        vm.recordLogs();
        _buyUsdc();
        (uint256 n, uint256 num, uint256 den) = _countScaled();

        uint256 paid = before - hook.reserveOf(pk.currency0);
        console2.log("USDC reserve (wei)   :", before);
        console2.log("BeliefScaled num/den :", num, den);
        console2.log("USDC paid out (wei)  :", paid);

        num;
        den;
        assertEq(n, 0, "a $1M reserve is above a 100-USDC target, so nothing is scaled");
        assertGt(paid, 80e6, "and the swap is paid, ~90 USDC at the 0.3% fee clamp");
    }

    /// The identical swap with a decimals-correct target (100 USDC) pays normally.
    function test_AnExplicitTargetStillApplies() public {
        hook.setReserveTarget(pk, pk.currency0, 100e6);
        hook.setBelief(pk, -DELTA_MAX);
        uint256 before = hook.reserveOf(pk.currency0);

        _buyUsdc();

        uint256 paid = before - hook.reserveOf(pk.currency0);
        console2.log("USDC paid out (wei), target 100 USDC:", paid);
        assertGt(paid, 80e6, "~90 USDC paid on a ~30,000 USDC swap at the 0.3% fee clamp");
    }

    /// The scaling is one-sided: collections in the same currency are never scaled, so in
    /// the default configuration the hook keeps charging USDC at full size while never
    /// paying USDC.
    function test_CollectionsInUsdcAreUnchanged() public {
        hook.setBelief(pk, DELTA_MAX);
        uint256 before = hook.reserveOf(pk.currency0);

        _buyUsdc();

        uint256 taken = hook.reserveOf(pk.currency0) - before;
        console2.log("USDC collected (wei), default target:", taken);
        assertGt(taken, 200e6, "the hook still collects ~1% of the USDC leg");
    }
}
