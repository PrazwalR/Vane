// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";

contract SignConventionTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;

    VaneHookHarness internal hook;
    PoolKey internal vaneKey;
    PoolKey internal plainKey;

    int256 internal constant DELTA_100BPS = int256(uint256(1 << 64)) / 100;

    int24 internal constant TICK_LOWER = -60000;
    int24 internal constant TICK_UPPER = 60000;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0x4444 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);

        vaneKey = PoolKey(currency0, currency1, 3000, 60, IHooks(hookAddr));
        hook.allowPool(vaneKey);
        manager.initialize(vaneKey, SQRT_PRICE_1_1);

        plainKey = PoolKey(currency0, currency1, 3000, 60, IHooks(address(0)));
        manager.initialize(plainKey, SQRT_PRICE_1_1);

        ModifyLiquidityParams memory liq = ModifyLiquidityParams(TICK_LOWER, TICK_UPPER, 1000 ether, 0);
        modifyLiquidityRouter.modifyLiquidity(vaneKey, liq, "");
        modifyLiquidityRouter.modifyLiquidity(plainKey, liq, "");

        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        hook.fundReserve(currency0, 1000 ether);
        hook.fundReserve(currency1, 1000 ether);
    }

    function _swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified)
        internal
        returns (int256 d0, int256 d1)
    {
        uint256 before0 = currency0.balanceOfSelf();
        uint256 before1 = currency1.balanceOfSelf();

        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );

        d0 = int256(currency0.balanceOfSelf()) - int256(before0);
        d1 = int256(currency1.balanceOfSelf()) - int256(before1);
    }

    function test_Sign_HookTakesWhenBuyingIntoPositiveBelief() public {
        (int256 p0, int256 p1) = _swap(plainKey, false, -1 ether);
        hook.setBelief(vaneKey, DELTA_100BPS);
        (int256 v0, int256 v1) = _swap(vaneKey, false, -1 ether);

        console2.log("plain currency0 received", p0);
        console2.log("plain currency1 paid    ", p1);
        console2.log("vane  currency0 received", v0);
        console2.log("vane  currency1 paid    ", v1);

        assertEq(v1, p1, "same numeraire paid, exact input");
        assertLt(v0, p0, "buyer into positive belief must receive strictly less risky asset");

        uint256 shortfall = uint256(p0 - v0);
        console2.log("risky asset forgone by buyer", shortfall);

        assertApproxEqRel(shortfall, 0.01 ether, 0.02e18, "offset must be ~1% of notional");
    }

    function test_Sign_HookPaysWhenSellingIntoPositiveBelief() public {
        (int256 p0, int256 p1) = _swap(plainKey, true, -1 ether);
        hook.setBelief(vaneKey, DELTA_100BPS);
        (int256 v0, int256 v1) = _swap(vaneKey, true, -1 ether);

        console2.log("plain currency0 sold    ", p0);
        console2.log("plain currency1 received", p1);
        console2.log("vane  currency0 sold    ", v0);
        console2.log("vane  currency1 received", v1);

        assertEq(v0, p0, "same risky asset sold, exact input");
        assertGt(v1, p1, "seller into positive belief must receive strictly more numeraire");

        uint256 benefit = uint256(v1 - p1);
        console2.log("extra numeraire paid to seller", benefit);

        // The belief was set to 100bps, but the PAYING side is bounded by the pool's own
        // fee — 3000, i.e. 30bps here — so the benefit tracks the fee rather than
        // deltaMax. That bound is what stops the favourable leg being priced better than
        // the market: at best it now breaks even against it, so there is no edge for an
        // arbitrageur to take out of the reserve.
        uint256 feeFraction = (1 ether * uint256(vaneKey.fee)) / 1_000_000;
        assertApproxEqRel(benefit, feeFraction, 0.02e18, "payout must be bounded by the pool fee, not deltaMax");
        assertLt(benefit, 0.01 ether, "and must be strictly below the 100bps belief it was set from");
    }

    function test_Sign_OffsetIsSignedNotAFee() public {
        // Each leg is measured from the same state. Run back to back in one block, the sell
        // would be a currency1 payout after a currency0 collection, which the hook withholds
        // (see `test_APayoutInTheOtherCurrencyIsWithheldForTheRestOfTheBlock`).
        hook.setBelief(vaneKey, DELTA_100BPS);
        uint256 start = vm.snapshotState();
        (int256 plainBuyGot,) = _swap(plainKey, false, -1 ether);
        (int256 vaneBuyGot,) = _swap(vaneKey, false, -1 ether);
        vm.revertToState(start);
        (, int256 plainSellGot) = _swap(plainKey, true, -1 ether);
        (, int256 vaneSellGot) = _swap(vaneKey, true, -1 ether);

        int256 buyerPenalty = plainBuyGot - vaneBuyGot;
        int256 sellerBenefit = vaneSellGot - plainSellGot;

        console2.log("buyer penalty ", buyerPenalty);
        console2.log("seller benefit", sellerBenefit);

        assertGt(buyerPenalty, 0, "buyer must be penalised");
        assertGt(sellerBenefit, 0, "seller must be compensated");
    }

    /// A collection in one currency followed by a payout in the other is the loop a stale
    /// reference leaks through, so within a block the hook does not pay, in one currency after
    /// collecting in the other, for ground the block's flow has already walked. A payout that
    /// unwinds belief carried in from earlier blocks walks new ground and is still paid: one dust
    /// collection does not cancel the next seller's bonus.
    function test_APayoutInTheOtherCurrencyIsWithheldOnlyOverGroundAlreadyWalked() public {
        hook.setBelief(vaneKey, DELTA_100BPS);
        uint256 start = vm.snapshotState();
        (, int256 plainSellGot) = _swap(plainKey, true, -1 ether);
        (, int256 paidSellGot) = _swap(vaneKey, true, -1 ether);
        vm.revertToState(start);

        // An exact-input buy settles the hook's offset in currency0, its output.
        _swap(vaneKey, false, -0.01 ether);
        assertTrue(hook.poolState(vaneKey.toId()).took0, "the hook collected currency0");
        (, int256 afterDustSellGot) = _swap(vaneKey, true, -1 ether);
        assertGt(paidSellGot, plainSellGot, "precondition: the sell is paid on its own");
        assertGt(afterDustSellGot, plainSellGot, "the seller is still paid for unwinding the carried belief");
        assertLe(afterDustSellGot, paidSellGot, "but not for the ground the dust buy walked");

        // Walking that same ground back and forth again is a loop, and is not paid.
        uint256 loop = vm.snapshotState();
        _swap(vaneKey, false, -1 ether);
        (, int256 reWalkGot) = _swap(vaneKey, true, -1 ether);
        vm.revertToState(loop);
        (, int256 reWalkPlainGot) = _swap(plainKey, true, -1 ether);
        reWalkPlainGot;
        assertLe(reWalkGot, afterDustSellGot, "re-walked ground earns no bonus");

        // The next block starts clean.
        vm.roll(block.number + 1);
        _swap(vaneKey, true, -0.01 ether);
        assertFalse(hook.poolState(vaneKey.toId()).took0, "the flags reset at the block boundary");
    }

    /// An exact-output sell settles in currency0 too, so a loop entirely in currency0 is still
    /// paid: a collection converts at a price no higher than a payout's, whatever the reference.
    function test_APayoutInTheSameCurrencyIsStillPaid() public {
        hook.setBelief(vaneKey, DELTA_100BPS);
        uint256 start = vm.snapshotState();
        (int256 plainIn,) = _swap(plainKey, true, 0.5 ether);
        vm.revertToState(start);
        _swap(vaneKey, false, -0.01 ether); // collects currency0
        (int256 vaneIn,) = _swap(vaneKey, true, 0.5 ether); // exact-output sell, pays in currency0
        assertGt(vaneIn, plainIn, "the seller pays in less currency0 than on the plain pool");
    }

    function test_Sign_NegativeBeliefInvertsDirection() public {
        (int256 p0, int256 p1) = _swap(plainKey, false, -1 ether);
        hook.setBelief(vaneKey, -DELTA_100BPS);
        (int256 v0, int256 v1) = _swap(vaneKey, false, -1 ether);

        assertEq(v1, p1, "same numeraire paid, exact input");
        assertGt(v0, p0, "buyer into negative belief must receive strictly more risky asset");
    }

    function test_ZeroBelief_IsExactNoOp() public {
        (int256 p0, int256 p1) = _swap(plainKey, true, -1 ether);
        (int256 v0, int256 v1) = _swap(vaneKey, true, -1 ether);

        assertEq(v0, p0, "currency0 flow must match plain pool exactly");
        assertEq(v1, p1, "currency1 flow must match plain pool exactly");
    }

    function test_Sign_ExactOutputBuyAlsoPenalisesBuyer() public {
        (int256 p0, int256 p1) = _swap(plainKey, false, 1 ether);
        hook.setBelief(vaneKey, DELTA_100BPS);
        (int256 v0, int256 v1) = _swap(vaneKey, false, 1 ether);

        console2.log("exact-out plain c0 recv", p0);
        console2.log("exact-out plain c1 paid", p1);
        console2.log("exact-out vane  c0 recv", v0);
        console2.log("exact-out vane  c1 paid", v1);

        bool worseOnZero = v0 < p0;
        bool worseOnOne = v1 < p1;
        assertTrue(worseOnZero || worseOnOne, "exact-output buyer must be penalised");
        assertFalse(v0 > p0 && v1 > p1, "buyer must never be better off on both legs");
    }
}
