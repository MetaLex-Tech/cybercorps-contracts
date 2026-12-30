// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DeployZKPassportEligibilityConditionScript} from "../script/deploy-zkpassport-eligibility-condition.s.sol";
import {DeploymentConstants} from "../script/libs/DeploymentConstants.sol";
import {EligibilityRules} from "../src/interfaces/IZKPassportEligibilityCondition.sol";
import {
    BoundData,
    NullifierType,
    ProofVerificationData,
    ProofVerificationParams,
    ServiceConfig
} from "../src/interfaces/IZKPassportVerifier.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {ZKPassportEligibilityCondition} from "../src/libs/conditions/ZKPassportEligibilityCondition.sol";
import {ZKPassportEligibilityConditionFactory} from "../src/libs/conditions/ZKPassportEligibilityConditionFactory.sol";
import {MockEligibilityHelper, MockEligibilityVerifier} from "./ZKPassportEligibilityConditionTest.t.sol";
import {Test} from "forge-std/Test.sol";
import {BeaconProxy} from "openzeppelin-contracts/proxy/beacon/BeaconProxy.sol";
import {Create2} from "openzeppelin-contracts/utils/Create2.sol";
import {Strings} from "openzeppelin-contracts/utils/Strings.sol";

/// @notice Verifies script/browser/deploy-zkpassport-eligibility-condition.html in an OS- and
///         compiler-metadata-independent way (matching DeployScripPoolFeeHookPageTest):
///         1. Recomputes every chain's CREATE2 addresses directly from the page's embedded creation
///            bytecodes and asserts they match the page's hardcoded `expected` addresses.
///         2. Deploys the page's exact embedded bytecodes through CREATE2_FACTORY on simulated
///            Sepolia, Base, and Ethereum, verifying all factory config values, the Sepolia sample
///            condition address/scope, and the hardened invariants (365-day cap, EOA verifier refusal,
///            and full maxValidityPeriod Sybil lock on short proofs).
contract DeployZKPassportEligibilityConditionPageTest is Test {
    address internal constant CORE_AUTH = 0x033012a1eDA6e2E00D12CD37c5b63B9440ef5E01;
    address internal constant METALEX_SAFE = 0x68Ab3F79622cBe74C9683aA54D7E1BBdCAE8003C;
    address internal constant ZKPASSPORT_VERIFIER = 0x1D000001000EFD9a6371f4d90bB8920D5431c0D8;
    uint256 internal constant DEFAULT_MAX_VALIDITY = 30 days;

    bytes32 internal constant CONDITION_IMPL_SALT =
        keccak256("MetaLexCyberCorp.ZKPassportEligibilityCondition.Impl.V1.0");
    bytes32 internal constant FACTORY_IMPL_SALT =
        keccak256("MetaLexCyberCorp.ZKPassportEligibilityConditionFactory.Impl.V1.0");
    bytes32 internal constant FACTORY_PROXY_SALT =
        keccak256("MetaLexCyberCorp.ZKPassportEligibilityConditionFactory.Proxy.V1.0");

    string internal page;
    bytes internal condCode;
    bytes internal factoryCode;
    bytes internal proxyCode;

    function setUp() public {
        page = vm.readFile("./script/browser/deploy-zkpassport-eligibility-condition.html");
        condCode = _extractHexConst('const CONDITION_IMPL_BYTECODE = "');
        factoryCode = _extractHexConst('const FACTORY_IMPL_BYTECODE = "');
        proxyCode = _extractHexConst('const PROXY_CREATION_CODE = "');
    }

    function test_page_expectedAddressesMatchEmbeddedBytecodes() public {
        DeployZKPassportEligibilityConditionScript script = new DeployZKPassportEligibilityConditionScript();
        assertEq(script.CONDITION_IMPL_SALT(), CONDITION_IMPL_SALT);
        assertEq(script.FACTORY_IMPL_SALT(), FACTORY_IMPL_SALT);
        assertEq(script.FACTORY_PROXY_SALT(), FACTORY_PROXY_SALT);

        address condImpl = Create2.computeAddress(CONDITION_IMPL_SALT, keccak256(condCode), CREATE2_FACTORY);
        address factImpl = Create2.computeAddress(FACTORY_IMPL_SALT, keccak256(factoryCode), CREATE2_FACTORY);

        address sepProxy = _predictProxy(factImpl, condImpl, script.SEPOLIA_DOMAIN(), true);
        address prodProxy = _predictProxy(factImpl, condImpl, script.PRODUCTION_DOMAIN(), false);

        // All 3 chain blocks (Sepolia, Base, Ethereum) share conditionImpl & factoryImpl.
        assertEq(
            vm.split(page, string.concat('conditionImpl: "', vm.toString(condImpl), '",')).length,
            4,
            "conditionImpl expected in all 3 chain blocks"
        );
        assertEq(
            vm.split(page, string.concat('factoryImpl: "', vm.toString(factImpl), '",')).length,
            4,
            "factoryImpl expected in all 3 chain blocks"
        );
        assertEq(
            vm.split(page, string.concat('factoryProxy: "', vm.toString(sepProxy), '",')).length,
            2,
            "Sepolia factoryProxy mismatch"
        );
        assertEq(
            vm.split(page, string.concat('factoryProxy: "', vm.toString(prodProxy), '",')).length,
            3,
            "Base/Ethereum factoryProxy mismatch"
        );

        // Verify Sepolia sample scope matches script.SEPOLIA_DOMAIN() + sample rules.
        EligibilityRules memory rules = _sampleRules();
        bytes32 rulesHash = keccak256(
            abi.encode(rules.allowedNationalities, rules.excludedNationalities, rules.minimumAge, rules.enforceSanctions)
        );
        bytes32 create2Salt = keccak256(abi.encode(script.SEPOLIA_DOMAIN(), rulesHash, bytes32(0)));
        string memory expectedSampleScope =
            string.concat("metalex-eligibility-v1:", Strings.toHexString(uint256(create2Salt), 32));
        assertEq(
            vm.split(page, string.concat('sampleScope: "', expectedSampleScope, '",')).length,
            2,
            "Sepolia sampleScope mismatch"
        );
    }

    function test_page_deploysHardenedContractsOfEachChain() public {
        uint256[3] memory chains = [DeploymentConstants.ETH_SEPOLIA, DeploymentConstants.BASE, DeploymentConstants.ETH];

        for (uint256 i = 0; i < chains.length; i++) {
            uint256 snap = vm.snapshotState();
            uint256 chainId = chains[i];
            bool isTestnet = DeploymentConstants.isTestnet(chainId);
            string memory domain = isTestnet ? "staging.cyberraise.metalex.tech" : "cyberraise.metalex.tech";

            vm.chainId(chainId);
            // Place a real BorgAuth owned by METALEX_SAFE at CORE_AUTH and code at ZKPASSPORT_VERIFIER.
            BorgAuth authImpl = new BorgAuth(METALEX_SAFE);
            vm.etch(CORE_AUTH, address(authImpl).code);
            // Set METALEX_SAFE role = 200 in CORE_AUTH storage (mapping userRoles at slot 1).
            vm.store(CORE_AUTH, keccak256(abi.encode(METALEX_SAFE, uint256(1))), bytes32(uint256(200)));
            vm.etch(ZKPASSPORT_VERIFIER, hex"60006000fd");

            address condImpl = _create2Deploy(CONDITION_IMPL_SALT, condCode);
            address factImpl = _create2Deploy(FACTORY_IMPL_SALT, factoryCode);

            bytes memory initData = abi.encodeCall(
                ZKPassportEligibilityConditionFactory.initialize,
                (CORE_AUTH, condImpl, domain, ZKPASSPORT_VERIFIER, DEFAULT_MAX_VALIDITY, isTestnet)
            );
            bytes memory proxyInitCode = abi.encodePacked(proxyCode, abi.encode(factImpl, initData));
            address factoryProxy = _create2Deploy(FACTORY_PROXY_SALT, proxyInitCode);

            ZKPassportEligibilityConditionFactory factory = ZKPassportEligibilityConditionFactory(factoryProxy);
            assertEq(factory.DEPLOY_VERSION(), "1.0");
            assertEq(factory.implementation(), condImpl);
            assertEq(address(factory.AUTH()), CORE_AUTH);
            assertEq(factory.verifier(), ZKPASSPORT_VERIFIER);
            assertEq(factory.expectedDomain(), domain);
            assertEq(factory.defaultMaxValidityPeriod(), DEFAULT_MAX_VALIDITY);
            assertEq(factory.devModeAllowed(), isTestnet);
            assertEq(factory.MAX_MAX_VALIDITY_PERIOD(), 365 days);

            // Hardening check: EOA verifier and >365d validity period refused on the HTML-deployed bytecode.
            vm.prank(METALEX_SAFE);
            vm.expectRevert(ZKPassportEligibilityConditionFactory.InvalidVerifier.selector);
            factory.setVerifier(address(0xBEEF));

            vm.prank(METALEX_SAFE);
            vm.expectRevert(ZKPassportEligibilityConditionFactory.InvalidMaxValidityPeriod.selector);
            factory.setDefaultMaxValidityPeriod(365 days + 1);

            if (isTestnet) {
                address sampleCond = factory.deployCondition(_sampleRules(), bytes32(0));
                assertEq(
                    vm.split(page, string.concat('sampleCondition: "', vm.toString(sampleCond), '",')).length,
                    2,
                    "deployed Sepolia sampleCondition must match page"
                );
                assertEq(ZKPassportEligibilityCondition(sampleCond).MAX_MAX_VALIDITY_PERIOD(), 365 days);
                assertEq(ZKPassportEligibilityCondition(sampleCond).MAX_COUNTRIES(), 200);
            }

            // Hardening check: prove embedded condition bytecode enforces the full maxValidityPeriod Sybil lock.
            MockEligibilityHelper mockHelper = new MockEligibilityHelper();
            MockEligibilityVerifier mockVerifier = new MockEligibilityVerifier();
            mockVerifier.setHelper(address(mockHelper));
            mockVerifier.setUniqueId(keccak256("html-passport-lock-test"));

            vm.prank(METALEX_SAFE);
            factory.setVerifier(address(mockVerifier));

            ZKPassportEligibilityCondition cond =
                ZKPassportEligibilityCondition(factory.deployCondition(_sampleRules(), keccak256("html-lock-check")));
            uint256 t0 = 1_760_000_000;
            vm.warp(t0);

            string memory scope = cond.expectedScope();
            bytes32[] memory publicInputs = new bytes32[](4);
            publicInputs[0] = keccak256(bytes(domain));
            publicInputs[1] = keccak256(bytes(scope));
            publicInputs[2] = bytes32(t0);
            publicInputs[3] = bytes32(uint256(NullifierType.NON_SALTED_NULLIFIER));

            address wallet1 = address(0x1111);
            address wallet2 = address(0x2222);

            ProofVerificationParams memory p1 = ProofVerificationParams({
                version: bytes32(uint256(1)),
                proofVerificationData: ProofVerificationData({
                    vkeyHash: bytes32(uint256(2)), proof: hex"1234", publicInputs: publicInputs
                }),
                committedInputs: abi.encode(BoundData({senderAddress: wallet1, chainId: chainId, customData: ""})),
                serviceConfig: ServiceConfig({
                    validityPeriodInSeconds: 1, domain: domain, scope: scope, devMode: false
                })
            });
            vm.prank(wallet1);
            cond.submitProof(p1);
            assertEq(cond.proofExpiry(wallet1), t0 + 1);
            assertEq(cond.uniqueIdentifierExpiry(keccak256("html-passport-lock-test")), t0 + DEFAULT_MAX_VALIDITY);

            vm.warp(t0 + 2);
            publicInputs[2] = bytes32(t0 + 2);
            ProofVerificationParams memory p2 = ProofVerificationParams({
                version: bytes32(uint256(1)),
                proofVerificationData: ProofVerificationData({
                    vkeyHash: bytes32(uint256(2)), proof: hex"1234", publicInputs: publicInputs
                }),
                committedInputs: abi.encode(BoundData({senderAddress: wallet2, chainId: chainId, customData: ""})),
                serviceConfig: ServiceConfig({
                    validityPeriodInSeconds: 1 days, domain: domain, scope: scope, devMode: false
                })
            });
            vm.prank(wallet2);
            vm.expectRevert(ZKPassportEligibilityCondition.ProofAlreadyUsed.selector);
            cond.submitProof(p2);

            vm.revertToState(snap);
        }
    }

    function _create2Deploy(bytes32 salt, bytes memory initCode) internal returns (address deployed) {
        (bool ok, bytes memory ret) = CREATE2_FACTORY.call(abi.encodePacked(salt, initCode));
        assertTrue(ok, "CREATE2 deployment failed");
        assertEq(ret.length, 20, "CREATE2 factory must return 20-byte address");
        deployed = address(bytes20(ret));
        assertTrue(deployed.code.length > 0, "deployed contract has no code");
    }

    function _predictProxy(address factImpl, address condImpl, string memory domain, bool devMode)
        internal
        view
        returns (address)
    {
        bytes memory initData = abi.encodeCall(
            ZKPassportEligibilityConditionFactory.initialize,
            (CORE_AUTH, condImpl, domain, ZKPASSPORT_VERIFIER, DEFAULT_MAX_VALIDITY, devMode)
        );
        bytes memory proxyInitCode = abi.encodePacked(proxyCode, abi.encode(factImpl, initData));
        return Create2.computeAddress(FACTORY_PROXY_SALT, keccak256(proxyInitCode), CREATE2_FACTORY);
    }

    function _sampleRules() internal pure returns (EligibilityRules memory) {
        string[] memory allowed = new string[](2);
        allowed[0] = "GBR";
        allowed[1] = "USA";
        return EligibilityRules({
            allowedNationalities: allowed,
            excludedNationalities: new string[](0),
            minimumAge: 18,
            enforceSanctions: false
        });
    }

    function _extractHexConst(string memory prefix) internal view returns (bytes memory) {
        string[] memory afterPrefix = vm.split(page, prefix);
        assertEq(afterPrefix.length, 2, string.concat("missing constant: ", prefix));
        string[] memory valueAndRest = vm.split(afterPrefix[1], '"');
        return vm.parseBytes(valueAndRest[0]);
    }
}
