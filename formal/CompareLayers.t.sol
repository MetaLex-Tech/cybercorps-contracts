// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {UnlockStartTimeType, UnlockingIntervalType} from "../src/CyberCorpConstants.sol";
import {SAFOData, SAFOExtension} from "../src/storage/extensions/SAFOExtension.sol";
import {ShareCertDataLayerLib} from "../src/storage/extensions/ShareCertDataLayerLib.sol";
import {
    CertificateData,
    DividendType,
    LiquidationPreferenceType,
    MandatoryConversionTrigger,
    RedemptionType,
    SeriesTerms,
    ShareCertData,
    SpecialVotingRight,
    SplitRecord,
    TransferRestriction
} from "../src/storage/extensions/ShareExtension.sol";
import {ShareExtensionLogic} from "../src/storage/extensions/ShareExtensionLogic.sol";
import {ShareCertDataLayer} from "../src/storage/extensions/ShareExtensionV3.sol";
import {Test} from "forge-std/Test.sol";

contract CompareLayers is Test {
    ShareExtensionLogic private logic;
    SAFOExtension private safo;

    function setUp() public {
        logic = new ShareExtensionLogic();
        safo = new SAFOExtension();
    }

    function payload(uint256 x, uint256 tag) private pure returns (bytes memory) {
        ShareCertDataLayer memory layer;
        if (x >= 2) {
            layer.terms = new SeriesTerms[](1);
            layer.terms[0].parValue = tag;
        }
        if (x % 2 == 1) {
            layer.certificateData = new CertificateData[](1);
            layer.certificateData[0].amountPaid = tag;
        }

        layer.overwriteConversionTriggers = x % 2 == 1;
        if (x >= 2) {
            layer.conversionTriggers = new MandatoryConversionTrigger[][](1);
            if (x >= 4) {
                layer.conversionTriggers[0] = new MandatoryConversionTrigger[](1);
                layer.conversionTriggers[0][0].primaryThreshold = tag;
            }
        }
        x = (x + 1) % 6;
        layer.overwriteVotingRights = x % 2 == 1;
        if (x >= 2) {
            layer.votingRights = new SpecialVotingRight[][](1);
            if (x >= 4) {
                layer.votingRights[0] = new SpecialVotingRight[](1);
                layer.votingRights[0][0].votesPerShare = tag;
            }
        }
        x = (x + 1) % 6;
        layer.overwriteTransferRestrictions = x % 2 == 1;
        if (x >= 2) {
            layer.transferRestrictions = new TransferRestriction[][](1);
            if (x >= 4) {
                layer.transferRestrictions[0] = new TransferRestriction[](1);
                layer.transferRestrictions[0][0].restrictionText = string(abi.encodePacked(uint8(tag)));
            }
        }
        x = (x + 1) % 6;
        layer.overwriteSplitHistory = x % 2 == 1;
        if (x >= 2) {
            layer.splitHistory = new SplitRecord[][](1);
            if (x >= 4) {
                layer.splitHistory[0] = new SplitRecord[](1);
                layer.splitHistory[0][0].numerator = tag;
            }
        }
        return abi.encode(layer);
    }

    // A fresh frame per payload bounds the ABI decoder's temporary memory.
    function checkResolution(uint256[9] calldata r) external pure {
        ShareCertData memory s = ShareCertDataLayerLib.resolve(payload(r[0], 1), payload(r[1], 2), payload(r[2], 3));
        assertEq(s.terms.parValue, r[3]);
        assertEq(s.certificateData.amountPaid, r[4]);
        uint256[4] memory ids;
        for (uint256 k; k < s.mandatoryConversionTriggers.length; ++k) {
            ids[0] = ids[0] * 10 + s.mandatoryConversionTriggers[k].primaryThreshold;
        }
        for (uint256 k; k < s.specialVotingRights.length; ++k) {
            ids[1] = ids[1] * 10 + s.specialVotingRights[k].votesPerShare;
        }
        for (uint256 k; k < s.transferRestrictions.length; ++k) {
            ids[2] = ids[2] * 10 + uint8(bytes(s.transferRestrictions[k].restrictionText)[0]);
        }
        for (uint256 k; k < s.splitHistory.length; ++k) {
            ids[3] = ids[3] * 10 + s.splitHistory[k].numerator;
        }
        for (uint256 k; k < 4; ++k) {
            assertEq(ids[k], r[5 + k]);
        }
    }

    function testLeanLayers() public view {
        uint256[9][] memory rows = abi.decode(vm.readFileBinary("test/res/layers.bin"), (uint256[9][]));
        for (uint256 i; i < rows.length; ++i) {
            this.checkResolution(rows[i]);
        }
    }

    function testLeanSeries() public view {
        uint256[15][] memory rows = abi.decode(vm.readFileBinary("test/res/series.bin"), (uint256[15][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[15] memory r = rows[i];
            SeriesTerms memory terms;
            terms.authorizedShares = r[0];
            terms.parValue = r[1];
            terms.isConvertible = r[2] != 0;
            terms.conversionPrice = r[3];
            terms.targetConversionSeriesId = string(new bytes(r[4]));
            terms.hasMandatoryConversion = r[5] != 0;
            terms.dividendType = DividendType(r[6]);
            terms.dividendRate = r[7];
            terms.dividendAccrualStartDate = r[8];
            terms.liquidationPreferenceType = LiquidationPreferenceType(r[9]);
            terms.participationCap = r[10];
            terms.isRedeemable = r[11] != 0;
            terms.redemptionPrice = r[12];
            terms.redemptionType = RedemptionType(r[13]);
            (bool valid,) = logic.validateSeriesTerms(terms);
            assertEq(valid, r[14] == 1);
        }
    }

    function testLeanCert() public view {
        uint256[6][] memory rows = abi.decode(vm.readFileBinary("test/res/cert.bin"), (uint256[6][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[6] memory r = rows[i];
            ShareCertDataLayer memory layer;
            layer.certificateData = new CertificateData[](1);
            layer.certificateData[0].isPartlyPaid = r[0] != 0;
            layer.certificateData[0].amountPaid = r[1];
            layer.certificateData[0].totalConsideration = r[2];
            (bool valid,) = logic.validateCertificateData(layer.certificateData[0]);
            assertEq(valid, r[3] == 1);
            (bool ok, bytes memory ret) =
                address(logic).staticcall(abi.encodeCall(logic.getPaymentPercentage, (abi.encode(layer))));
            assertEq(ok, r[4] == 1);
            if (ok) assertEq(abi.decode(ret, (uint256)), r[5]);
            else assertEq(ret, abi.encodeWithSignature("Panic(uint256)", 0x11));
        }
    }

    function testLeanSAFO() public view {
        uint256[12][] memory rows = abi.decode(vm.readFileBinary("test/res/safo.bin"), (uint256[12][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[12] memory r = rows[i];
            SAFOData memory s;
            s.schemaVersion = uint8(r[0]);
            s.minProjectReserve = r[1];
            s.outsideDateEnabled = r[2] != 0;
            s.outsideDate = r[3];
            s.hasUnlockParameters = r[4] != 0;
            s.unlockStartTimeType = UnlockStartTimeType(r[5]);
            s.unlockStartTime = r[6];
            s.unlockingPeriod = r[7];
            s.unlockingCliffPeriod = r[8];
            s.unlockingCliffPercentage = r[9];
            s.unlockingIntervalType = UnlockingIntervalType(r[10]);
            (bool ok, bytes memory ret) = address(safo).staticcall(abi.encodeCall(safo.encodeExtensionData, (s)));
            assertEq(ok, r[11] == 1);
            if (ok) {
                bytes memory encoded = abi.decode(ret, (bytes));
                assertEq(encoded, abi.encode(s));
                assertTrue(safo.validateExtensionData(encoded));
                (bool padded,) = address(safo)
                    .staticcall(abi.encodeCall(safo.validateExtensionData, (bytes.concat(encoded, hex"00"))));
                assertFalse(padded);
            }
        }
    }

    function testLeanSplit() public view {
        uint256[7][] memory rows = abi.decode(vm.readFileBinary("test/res/split.bin"), (uint256[7][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[7] memory r = rows[i];
            ShareCertDataLayer memory layer;
            layer.terms = new SeriesTerms[](1);
            layer.terms[0].authorizedShares = r[2];
            layer.terms[0].parValue = r[3];
            layer.splitHistory = new SplitRecord[][](1);
            layer.conversionTriggers = new MandatoryConversionTrigger[][](1);
            layer.conversionTriggers[0] = new MandatoryConversionTrigger[](1);
            layer.conversionTriggers[0][0].primaryThreshold = r[3];
            (bool ok, bytes memory ret) = address(logic)
                .staticcall(abi.encodeCall(logic.recordStockSplit, (abi.encode(layer), r[0], r[1], "fixture", 100)));
            assertEq(ok, r[4] == 1);
            if (!ok) {
                if (r[0] != 0 && r[1] != 0 && r[0] != r[1]) {
                    assertEq(ret, abi.encodeWithSignature("Panic(uint256)", 0x11));
                }
                continue;
            }
            ShareCertDataLayer memory afterSplit = logic.decodeExtensionData(abi.decode(ret, (bytes)));
            assertEq(afterSplit.terms[0].authorizedShares, r[5]);
            assertEq(afterSplit.terms[0].parValue, r[6]);
            assertEq(afterSplit.conversionTriggers[0][0].primaryThreshold, r[6]);
            (bool valid,) = logic.validateSeriesTerms(afterSplit.terms[0]);
            assertEq(valid, r[5] > 0 && r[6] > 0);
            assertEq(afterSplit.splitHistory[0].length, 1);
            assertEq(afterSplit.splitHistory[0][0].numerator, r[0]);
            assertEq(afterSplit.splitHistory[0][0].denominator, r[1]);
        }
    }
}
