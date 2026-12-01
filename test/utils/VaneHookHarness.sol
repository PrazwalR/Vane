// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";

import {VaneHook} from "../../src/VaneHook.sol";
import {VaneConfig} from "../../src/config/VaneConfig.sol";

contract VaneHookHarness is VaneHook {
    using PoolIdLibrary for PoolKey;

    constructor(IPoolManager manager, VaneConfig memory config, address owner) VaneHook(manager, config, owner) {}

    // Each setter writes one field of a packed word in place, at the offsets in PoolStateLib,
    // rather than unpacking and repacking the whole word: the repacking inlined both codecs
    // into every setter and put the harness over the 24,576-byte runtime limit. The
    // round-trip tests in Variance.t.sol and ConfigRoundTrip.t.sol pin the offsets.
    uint256 private constant MASK_64 = 0xFFFFFFFFFFFFFFFF;

    function _writeState(PoolKey calldata key, uint256 offset, uint256 value) private {
        PoolId id = key.toId();
        _state[id] = bytes32((uint256(_state[id]) & ~(MASK_64 << offset)) | ((value & MASK_64) << offset));
    }

    function setBelief(PoolKey calldata key, int256 newDeltaX64) external {
        _writeState(key, 184, uint256(uint64(int64(newDeltaX64))));
    }

    function setKappa(PoolKey calldata key, uint64 kappaX64) external {
        PoolId id = key.toId();
        _aux[id] = bytes32((uint256(_aux[id]) & ~(MASK_64 << 104)) | (uint256(kappaX64) << 104));
    }

    function setFlowVar(PoolKey calldata key, uint64 flowVar) external {
        _writeState(key, 120, flowVar);
    }

    function setVarOne(PoolKey calldata key, uint64 varOneX32) external {
        _writeState(key, 56, varOneX32);
    }
}
