// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Deployers} from "v4-core-test/utils/Deployers.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {VaneHookHarness} from "./utils/VaneHookHarness.sol";
import {Fixtures} from "./utils/Fixtures.sol";
import {VaneHook} from "../src/VaneHook.sol";

/// Minimal ERC-20 whose transfer/transferFrom/approve return NOTHING, like USDT, BNB and
/// OMG on Ethereum mainnet.
contract NoReturnToken {
    string public name = "Tether USD (no-return mock)";
    string public symbol = "USDT";
    uint8 public decimals = 6;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function approve(address spender, uint256 amount) external {
        allowance[msg.sender][spender] = amount;
    }

    function transfer(address to, uint256 amount) external {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
    }

    function transferFrom(address from, address to, uint256 amount) external {
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) allowance[from][msg.sender] = a - amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
    }
}

/// ERC-20 that moves the balance but returns `false` (the Tether Gold behaviour listed in
/// weird-erc20).
contract ReturnsFalseToken {
    uint8 public decimals = 6;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return false;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return false;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) allowance[from][msg.sender] = a - amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return false;
    }
}

/// Funds a hook's ERC-6909 reserve the way any v4 integrator with a safe transfer would:
/// sync, low-level transferFrom that tolerates a missing return value, settle, mint the
/// claims to the hook. Shows the PoolManager itself accepts the token.
contract TokenFundingTest is Test, Deployers {
    VaneHookHarness internal hook;

    function setUp() public {
        deployFreshManagerAndRouters();
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags ^ (0x70C1 << 144));
        deployCodeTo(
            "VaneHookHarness.sol:VaneHookHarness", abi.encode(manager, Fixtures.config(), address(this)), hookAddr
        );
        hook = VaneHookHarness(hookAddr);
    }

    /// USDT-style token: the owner cannot fund the reserve through `fundReserve` at all.
    /// A token whose transfer functions return nothing, as USDT's do, funds the reserve and
    /// is withdrawn back in full.
    function test_ATokenThatReturnsNothingFundsAndWithdraws() public {
        NoReturnToken t = new NoReturnToken();
        t.mint(address(this), 1_000_000e6);
        t.approve(address(hook), type(uint256).max);
        Currency c = Currency.wrap(address(t));
        hook.fundReserve(c, 1_000_000e6);
        assertEq(hook.reserveOf(c), 1_000_000e6);
        hook.withdrawReserve(c, 1_000_000e6, address(0xBEEF));
        assertEq(t.balanceOf(address(0xBEEF)), 1_000_000e6);
        assertEq(hook.reserveOf(c), 0);
    }

    /// A token that returns `false` is refused at funding, rather than funded into claims that
    /// the manager's own transfer out would then refuse to release.
    function test_ATokenThatReturnsFalseIsRefusedAtFunding() public {
        ReturnsFalseToken t = new ReturnsFalseToken();
        t.mint(address(this), 1_000e6);
        t.approve(address(hook), type(uint256).max);
        vm.expectRevert();
        hook.fundReserve(Currency.wrap(address(t)), 1_000e6);
    }

    function test_AWithdrawalCannotBeStrandedOnTheHookOrTheManager() public {
        NoReturnToken t = new NoReturnToken();
        t.mint(address(this), 10e6);
        t.approve(address(hook), type(uint256).max);
        Currency c = Currency.wrap(address(t));
        hook.fundReserve(c, 10e6);
        vm.expectRevert(VaneHook.Vane__RecipientIsZero.selector);
        hook.withdrawReserve(c, 1e6, address(hook));
        vm.expectRevert(VaneHook.Vane__RecipientIsZero.selector);
        hook.withdrawReserve(c, 1e6, address(manager));
    }
}
