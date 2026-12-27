// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

interface IDeployedHook {
    function poolManager() external view returns (address);
    function AUTH() external view returns (address);
    function metalexRecipient() external view returns (address);
    function metalexFeeSwitchedOff() external view returns (bool);
}

interface IDeployedBorgAuth {
    function userRoles(address user) external view returns (uint256);
    function OWNER_ROLE() external view returns (uint256);
}

/// @notice Checks the data in script/browser/deploy-scrip-pool-fee-hook.html: the addresses, the constructor
///         arguments, the permission bits, and that the bytes in the page deploy contracts with the right values.
///
///         The test uses only the bytes in the page and the values below. It imports nothing from src/ or script/,
///         because the page deploys a fixed version of the contracts and a later change of the source must not
///         change it. script/browser/generate-scrip-pool-fee-hook-page.py compares the bytes with the frozen
///         compiler inputs and, by hand, with the current source.
contract DeployScripPoolFeeHookPageTest is Test {
    struct PageChain {
        uint256 id;
        bool testnet;
        address poolManager;
        address recipient;
        address borgAuth;
        bytes32 hookSalt;
        address hook;
        bytes authInitCode;
        bytes hookInitCode;
    }

    address internal constant TREASURY_SAFE = 0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C;
    address internal constant TEST_RECIPIENT = 0x3B12Bfc36931155A8Dc26c6636D0C888E9a3F55C;
    address internal constant MAINNET_BORG_AUTH = 0xa2F1AdBc222b2A261D1B8bC18f5Dc972E4e1336C;
    address internal constant TESTNET_BORG_AUTH = 0xAD05FB5110F53E874467F249A539f19bcEc696E2;

    /// @dev The low 14 bits of a Uniswap v4 hook address are its permissions: beforeInitialize, afterSwap and
    ///      afterSwapReturnsDelta.
    uint160 internal constant HOOK_MASK = uint160((1 << 14) - 1);
    uint160 internal constant HOOK_FLAGS = uint160((1 << 13) | (1 << 6) | (1 << 2));

    string internal page;
    string internal json;
    bytes32 internal authSalt;
    bytes internal authCode;
    bytes internal hookCode;

    function setUp() public {
        page = vm.readFile("./script/browser/deploy-scrip-pool-fee-hook.html");
        string[] memory parts = vm.split(page, '<script type="application/json" id="deployment-data">');
        assertEq(parts.length, 2, "the page has one data block");
        json = vm.split(parts[1], "</script>")[0];
        authSalt = vm.parseJsonBytes32(json, ".borgAuthSalt");
        authCode = vm.parseJsonBytes(json, ".borgAuthCreationCode");
        hookCode = vm.parseJsonBytes(json, ".hookCreationCode");
    }

    function test_page_argumentsAndAddressesOfEachChain() public view {
        assertEq(authSalt, keccak256("MetaLexCyberCorp.ScripPoolFeeHook.Auth.V1"));
        assertEq(vm.parseJsonAddress(json, ".factory"), CREATE2_FACTORY);
        assertEq(
            vm.split(page, string.concat('const FACTORY = "', vm.toString(CREATE2_FACTORY), '";')).length,
            2,
            "the page sends to the factory"
        );
        assertEq(vm.parseJsonUint(json, ".hookFlags"), HOOK_FLAGS);
        assertEq(vm.parseJsonUint(json, ".hookFlagMask"), HOOK_MASK);
        assertFalse(vm.keyExistsJson(json, ".chains[7]"), "seven chains");

        // The addresses commit to every byte of the init code, so a change in the page's bytes fails here.
        _check(0, 84532, 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408, 0x8Fb56611086396A77eC1A8aFfB41a528eAaFE044);
        _check(1, 11155111, 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543, 0x2A4a6D667b33350E45AB24B1Ab5d5b02BD9ae044);
        _check(2, 8453, 0x498581fF718922c3f8e6A244956aF099B2652b2b, 0x2AC4892417A15226289Fc2852DB6CA857326A044);
        _check(3, 42161, 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32, 0x0D02382320bf1D69e16D739eCebf2185115f6044);
        _check(4, 1, 0x000000000004444c5dc75cB358380D2e3dE08A90, 0xF864a6f2ba08aB401c06c89291BeF7624d126044);
        _check(5, 4663, 0x8366a39CC670B4001A1121B8F6A443A643e40951, 0x4A34C8E177B65C222af408949951ac360F44A044);
        _check(6, 10, 0x9a13F98Cb987694C9F086b1F5eB990EeA8264Ec3, 0x9392150603A58228c0dA844cc0A3b2a27862E044);
    }

    function _check(uint256 i, uint256 id, address poolManager, address hook) internal view {
        PageChain memory chain = _chain(i);
        bool testnet = id == 84532 || id == 11155111;
        assertEq(chain.id, id, "order of the chains");
        assertEq(chain.testnet, testnet, "testnet");
        assertEq(chain.poolManager, poolManager, "PoolManager");
        assertEq(chain.recipient, testnet ? TEST_RECIPIENT : TREASURY_SAFE, "recipient");
        assertEq(chain.borgAuth, testnet ? TESTNET_BORG_AUTH : MAINNET_BORG_AUTH, "BorgAuth");
        assertEq(chain.hook, hook, "hook");
        assertEq(uint160(chain.hook) & HOOK_MASK, HOOK_FLAGS, "permission bits");
        assertEq(
            chain.borgAuth,
            vm.computeCreate2Address(authSalt, keccak256(chain.authInitCode), CREATE2_FACTORY),
            "the BorgAuth address follows from the init code"
        );
        assertEq(
            chain.hook,
            vm.computeCreate2Address(chain.hookSalt, keccak256(chain.hookInitCode), CREATE2_FACTORY),
            "the hook address follows from the init code"
        );
    }

    function test_page_deploysTheContractsOfEachChain() public {
        for (uint256 i = 0; i < 7; i++) {
            uint256 snapshot = vm.snapshotState();
            PageChain memory chain = _chain(i);
            vm.chainId(chain.id);
            vm.etch(chain.poolManager, hex"00"); // the hook's constructor refuses a PoolManager without code

            _send(chain.borgAuth, abi.encodePacked(authSalt, chain.authInitCode));
            _send(chain.hook, abi.encodePacked(chain.hookSalt, chain.hookInitCode));
            IDeployedHook hook = IDeployedHook(chain.hook);
            assertEq(hook.poolManager(), chain.poolManager);
            assertEq(hook.AUTH(), chain.borgAuth);
            assertEq(hook.metalexRecipient(), chain.recipient);
            assertFalse(hook.metalexFeeSwitchedOff());
            IDeployedBorgAuth auth = IDeployedBorgAuth(chain.borgAuth);
            assertEq(auth.userRoles(chain.recipient), auth.OWNER_ROLE());
            assertEq(auth.userRoles(address(this)), 0, "the deployer has no role");

            // A repeated transaction fails, so it cannot make a second contract.
            (bool success,) = CREATE2_FACTORY.call{gas: 3_000_000}(abi.encodePacked(chain.hookSalt, chain.hookInitCode));
            assertFalse(success, "the factory accepts each contract once");
            vm.revertToState(snapshot);
        }
    }

    function _send(address expected, bytes memory payload) internal {
        assertEq(expected.code.length, 0, "not deployed yet");
        (bool success, bytes memory result) = CREATE2_FACTORY.call(payload);
        assertTrue(success, "the factory refused the transaction");
        assertEq(address(bytes20(result)), expected, "the factory returns the address of the page");
        assertGt(expected.code.length, 0, "deployed");
    }

    function _chain(uint256 i) internal view returns (PageChain memory chain) {
        string memory key = string.concat(".chains[", vm.toString(i), "].");
        chain.id = vm.parseJsonUint(json, string.concat(key, "id"));
        chain.testnet = vm.parseJsonBool(json, string.concat(key, "testnet"));
        chain.poolManager = vm.parseJsonAddress(json, string.concat(key, "poolManager"));
        chain.recipient = vm.parseJsonAddress(json, string.concat(key, "recipient"));
        chain.borgAuth = vm.parseJsonAddress(json, string.concat(key, "borgAuth"));
        chain.hookSalt = vm.parseJsonBytes32(json, string.concat(key, "hookSalt"));
        chain.hook = vm.parseJsonAddress(json, string.concat(key, "hook"));
        chain.authInitCode = abi.encodePacked(authCode, abi.encode(chain.recipient));
        chain.hookInitCode = abi.encodePacked(hookCode, abi.encode(chain.poolManager, chain.borgAuth, chain.recipient));
    }
}
