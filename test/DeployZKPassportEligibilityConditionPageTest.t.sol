// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DeployZKPassportEligibilityConditionScript} from "../script/deploy-zkpassport-eligibility-condition.s.sol";
import {DeploymentConstants} from "../script/libs/DeploymentConstants.sol";
import {EligibilityRules} from "../src/interfaces/IZKPassportEligibilityCondition.sol";
import {ZKPassportEligibilityCondition} from "../src/libs/conditions/ZKPassportEligibilityCondition.sol";
import {ZKPassportEligibilityConditionFactory} from "../src/libs/conditions/ZKPassportEligibilityConditionFactory.sol";
import {Test} from "forge-std/Test.sol";
import {BeaconProxy} from "openzeppelin-contracts/proxy/beacon/BeaconProxy.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Create2} from "openzeppelin-contracts/utils/Create2.sol";
import {Strings} from "openzeppelin-contracts/utils/Strings.sol";

/// @notice Verifies that script/browser/deploy-zkpassport-eligibility-condition.html embeds the exact
///         creation bytecodes and predicted CREATE2 addresses produced by the current contracts and
///         DeployZKPassportEligibilityConditionScript. Any Solidity or compiler drift fails this test.
contract DeployZKPassportEligibilityConditionPageTest is Test {
    string internal page;

    function setUp() public {
        page = vm.readFile("./script/browser/deploy-zkpassport-eligibility-condition.html");
    }

    function test_page_creationBytecodesMatchCurrentBuild() public view {
        bytes memory condCode = _extractHexConst("const CONDITION_IMPL_BYTECODE = \"");
        bytes memory factoryCode = _extractHexConst("const FACTORY_IMPL_BYTECODE = \"");
        bytes memory proxyCode = _extractHexConst("const PROXY_CREATION_CODE = \"");

        assertEq(
            keccak256(condCode),
            keccak256(type(ZKPassportEligibilityCondition).creationCode),
            "CONDITION_IMPL_BYTECODE out of sync with compiled ZKPassportEligibilityCondition"
        );
        assertEq(
            keccak256(factoryCode),
            keccak256(type(ZKPassportEligibilityConditionFactory).creationCode),
            "FACTORY_IMPL_BYTECODE out of sync with compiled ZKPassportEligibilityConditionFactory"
        );
        assertEq(
            keccak256(proxyCode),
            keccak256(type(ERC1967Proxy).creationCode),
            "PROXY_CREATION_CODE out of sync with compiled ERC1967Proxy"
        );
    }

    function test_page_expectedAddressesMatchScriptPredictions() public {
        DeployZKPassportEligibilityConditionScript script = new DeployZKPassportEligibilityConditionScript();

        DeployZKPassportEligibilityConditionScript.Deployed memory sepolia =
            script.predictAddresses(script.configForChain(DeploymentConstants.ETH_SEPOLIA));
        DeployZKPassportEligibilityConditionScript.Deployed memory base =
            script.predictAddresses(script.configForChain(DeploymentConstants.BASE));
        DeployZKPassportEligibilityConditionScript.Deployed memory eth =
            script.predictAddresses(script.configForChain(DeploymentConstants.ETH));

        assertEq(base.conditionImpl, eth.conditionImpl, "Base and Ethereum condition impl must match");
        assertEq(base.factoryImpl, eth.factoryImpl, "Base and Ethereum factory impl must match");
        assertEq(base.factoryProxy, eth.factoryProxy, "Base and Ethereum factory proxy must match");

        // All three chains share the same implementation addresses; Sepolia has its own factoryProxy.
        assertEq(
            vm.split(page, string.concat('conditionImpl: "', vm.toString(base.conditionImpl), '",')).length,
            4,
            "conditionImpl expected in all 3 chain blocks"
        );
        assertEq(
            vm.split(page, string.concat('factoryImpl: "', vm.toString(base.factoryImpl), '",')).length,
            4,
            "factoryImpl expected in all 3 chain blocks"
        );
        assertEq(
            vm.split(page, string.concat('factoryProxy: "', vm.toString(sepolia.factoryProxy), '",')).length,
            2,
            "Sepolia factoryProxy mismatch"
        );
        assertEq(
            vm.split(page, string.concat('factoryProxy: "', vm.toString(base.factoryProxy), '",')).length,
            3,
            "Base/Ethereum factoryProxy mismatch"
        );

        // Verify Sepolia sample condition address and scope (GBR/USA, 18+, sanctions=false, salt=0).
        string[] memory allowed = new string[](2);
        allowed[0] = "GBR";
        allowed[1] = "USA";
        EligibilityRules memory rules = EligibilityRules({
            allowedNationalities: allowed,
            excludedNationalities: new string[](0),
            minimumAge: 18,
            enforceSanctions: false
        });
        bytes32 rulesHash = keccak256(
            abi.encode(rules.allowedNationalities, rules.excludedNationalities, rules.minimumAge, rules.enforceSanctions)
        );
        bytes32 create2Salt = keccak256(abi.encode(script.SEPOLIA_DOMAIN(), rulesHash, bytes32(0)));
        string memory expectedSampleScope =
            string.concat("metalex-eligibility-v1:", Strings.toHexString(uint256(create2Salt), 32));
        bytes32 beaconInitCodeHash =
            keccak256(abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(sepolia.factoryProxy, bytes(""))));
        address expectedSampleCondition = Create2.computeAddress(create2Salt, beaconInitCodeHash, sepolia.factoryProxy);

        assertEq(
            vm.split(page, string.concat('sampleCondition: "', vm.toString(expectedSampleCondition), '",')).length,
            2,
            "Sepolia sampleCondition mismatch"
        );
        assertEq(
            vm.split(page, string.concat('sampleScope: "', expectedSampleScope, '",')).length,
            2,
            "Sepolia sampleScope mismatch"
        );
    }

    function _extractHexConst(string memory prefix) internal view returns (bytes memory) {
        string[] memory afterPrefix = vm.split(page, prefix);
        assertEq(afterPrefix.length, 2, string.concat("missing constant: ", prefix));
        string[] memory valueAndRest = vm.split(afterPrefix[1], '"');
        return vm.parseBytes(valueAndRest[0]);
    }
}
