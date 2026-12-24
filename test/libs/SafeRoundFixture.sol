// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {CyberAgreementRegistry} from "../../src/CyberAgreementRegistry.sol";
import {SecurityClass, SecuritySeries} from "../../src/CyberCorpConstants.sol";
import {LedgerEntryToken} from "../../src/LedgerEntryToken.sol";
import {RoundManager} from "../../src/RoundManager.sol";
import {CyberCertData} from "../../src/interfaces/IRoundManager.sol";
import {EIP712Lib} from "../../src/libs/EIP712Lib.sol";
import {Round, RoundLib, RoundType} from "../../src/libs/RoundLib.sol";
import {EOI} from "../../src/storage/RoundManagerStorage.sol";
import {CyberCorpHelper, MockPaymentToken} from "../RoundManagerTest.t.sol";
import {AgreementDigestLib, SafeTestLib} from "./SafeTestLib.sol";

/// @notice Round terms, digests and signatures for a company whose officer is a 2-of-3 Safe. The test sets
/// the state variables in its setUp.
abstract contract SafeRoundFixture is Test {
    using RoundLib for Round;

    MockPaymentToken internal paymentToken;
    CyberAgreementRegistry internal registry;
    address internal corp;
    RoundManager internal roundManager;

    address internal officerSafe;
    address[] internal owners;
    uint256[] internal keys;
    address internal investor;
    uint256 internal investorKey;
    uint256 internal start;

    uint256 internal constant MIN_TICKET = 1000 * 10 ** 6;
    uint256 internal constant MAX_TICKET = 100000 * 10 ** 6;
    uint256 internal constant RAISE_CAP = 1000000 * 10 ** 6;
    uint256 internal constant PRICE_PER_UNIT = 10 * 10 ** 18;
    uint256 internal constant VALUATION = 10000000 * 10 ** 18;
    uint256 internal constant DURATION = 30 days;
    uint256 internal constant SALT = 1;

    function _createSafeOwners() internal {
        for (uint256 i = 0; i < 3; i++) {
            (address safeOwner, uint256 key) = makeAddrAndKey(string.concat("safeOwner", vm.toString(i)));
            owners.push(safeOwner);
            keys.push(key);
        }
    }

    function _assertComplete(bytes32 roundId, bytes32 agreementId, address holder) internal view {
        assertTrue(registry.hasSigned(agreementId, officerSafe), "the officer Safe signed");
        assertTrue(registry.hasSigned(agreementId, holder), "the investor signed");
        assertTrue(registry.isFinalized(agreementId), "the agreement is final");
        assertEq(LedgerEntryToken(roundManager.getRound(roundId).certPrinter[0]).balanceOf(holder), 1, "LET issued");
    }

    function _createRound(RoundType roundType) internal returns (bytes32) {
        (Round memory draft, CyberCertData[] memory certs) = _draft(roundType);
        draft.escrowedSignature = _roundSignature(roundType, RAISE_CAP, _keys(0, 1));
        vm.prank(officerSafe);
        return roundManager.createRound(draft, certs);
    }

    function _draft(RoundType roundType) internal view returns (Round memory draft, CyberCertData[] memory certs) {
        string[] memory legend = new string[](1);
        legend[0] = "Legend";
        certs = new CyberCertData[](1);
        certs[0] = CyberCertData({
            name: "Equity",
            symbol: "EQ",
            uri: "ipfs://eq",
            securityClass: SecurityClass.CommonStock,
            securitySeries: SecuritySeries.NA,
            extension: address(0),
            seriesData: bytes(""),
            defaultLegend: legend
        });
        string[] memory officerValues = new string[](2);
        officerValues[0] = "Safe Officer";
        officerValues[1] = "Multisig";
        draft = RoundLib.draft().setTickets(
            SecuritySeries.SeriesSeed, roundType, false, false, false, RAISE_CAP, MIN_TICKET, MAX_TICKET,
            address(paymentToken), PRICE_PER_UNIT, VALUATION, start, start + DURATION
        ).setAgreement(
            CyberCorpHelper.TEMPLATE_ID, officerSafe, "Officer", "CEO", new string[](1), officerValues,
            new bytes[](1), new address[](0), ""
        );
    }

    function _roundId(RoundType roundType) internal view returns (bytes32) {
        return _roundId(roundType, RAISE_CAP);
    }

    function _roundId(RoundType roundType, uint256 raiseCap) internal view returns (bytes32) {
        return CyberCorpHelper.computeRoundId(
            SecuritySeries.SeriesSeed, raiseCap, MIN_TICKET, MAX_TICKET, roundType, start, start + DURATION,
            CyberCorpHelper.TEMPLATE_ID, address(paymentToken), PRICE_PER_UNIT, VALUATION, corp
        );
    }

    function _roundSignature(RoundType roundType, uint256 raiseCap, uint256[] memory signerKeys)
        internal
        view
        returns (bytes memory)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                CyberCorpHelper.ESCROWEDSIGNATUREDATA_TYPEHASH, _roundId(roundType, raiseCap),
                uint8(SecuritySeries.SeriesSeed), raiseCap, MIN_TICKET, MAX_TICKET, uint8(roundType), start,
                start + DURATION, CyberCorpHelper.TEMPLATE_ID, address(paymentToken), PRICE_PER_UNIT, VALUATION, corp
            )
        );
        return SafeTestLib.sign(
            vm, officerSafe, EIP712Lib.hashTypedData("RoundManager", "1", address(roundManager), structHash), signerKeys
        );
    }

    function _eoi() internal pure returns (EOI memory) {
        return EOI({
            name: "Test Investor",
            investorType: "Entity",
            jurisdiction: "US",
            contact: "test@example.com",
            minAmount: MIN_TICKET,
            maxAmount: MAX_TICKET,
            expiry: 0,
            naturalPerson: false,
            lexchexDetails: CyberCorpHelper.emptyLex()
        });
    }

    function _agreementId(address investorAccount) internal view returns (bytes32) {
        address[] memory parties = new address[](2);
        parties[0] = officerSafe;
        parties[1] = investorAccount;
        return keccak256(
            abi.encode(CyberCorpHelper.TEMPLATE_ID, SALT, new string[](1), parties, bytes32(0), address(roundManager))
        );
    }

    function _eoiDigest(address investorAccount) internal view returns (bytes32) {
        (string memory uri,, string[] memory globalFields, string[] memory partyFields) =
            registry.getTemplateDetails(CyberCorpHelper.TEMPLATE_ID);
        return AgreementDigestLib.digest(
            registry, _agreementId(investorAccount), investorAccount, uri, globalFields, partyFields,
            new string[](1), new string[](2)
        );
    }

    function _submitAsInvestor(bytes32 roundId) internal returns (bytes32 agreementId) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(investorKey, _eoiDigest(investor));
        vm.prank(investor);
        (agreementId,) = roundManager.submitEOI(
            roundId, _eoi(), new string[](1), new string[](2), abi.encodePacked(r, s, v), SALT, new address[](0), bytes32(0)
        );
        assertEq(agreementId, _agreementId(investor));
    }

    function _keys(uint256 a) internal view returns (uint256[] memory out) {
        out = new uint256[](1);
        out[0] = keys[a];
    }

    function _keys(uint256 a, uint256 b) internal view returns (uint256[] memory out) {
        out = new uint256[](2);
        out[0] = keys[a];
        out[1] = keys[b];
    }
}
