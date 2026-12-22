// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ICyberScrip} from "../interfaces/ICyberScrip.sol";
import {ProportionalVaultMath} from "../libs/ProportionalVaultMath.sol";
import {IssuanceManagerStorage as IM} from "../storage/IssuanceManagerStorage.sol";

import {SplitMath} from "./SplitMath.sol";
import {Math} from "openzeppelin-contracts/utils/math/Math.sol";

interface ISplitIssuance {
    function splitVault(address printer, uint256 id, uint64 n, uint64 d, uint8 step) external returns (uint256);
}

interface ISplitPrinter {
    function rewriteSplitUnits(uint256 tokenId, uint256 units) external;
}

/// @dev Delegate-called on the issuer. The capitalization manager owns enumeration and sequencing.
library SplitLedger {
    error NotCapitalizationManager();

    event VaultRemainder(
        address indexed printer, uint256 indexed tokenId, uint256 claim, uint256 maximum, uint64 denominator
    );

    // 0 = validate pool, 1 = validate lot, 2 = stage lot, 3 = publish pool.
    function vault(address printer, uint256 id, uint64 n, uint64 d, uint8 step) external returns (uint256) {
        IM.IssuanceManagerData storage im = IM.issuanceManagerStorage();
        if (msg.sender != im.capitalizationManager) revert NotCapitalizationManager();
        IM.CertScripUnitPool storage pool = im.certScripUnitPools[printer];
        uint256 nextEpoch = pool.vaultEpoch + 1;
        if (step == 0 || step == 3) {
            uint256 assets = SplitMath.scale(pool.totalAssetsWad, n, d);
            (uint256 a, uint256 b) = IM._getScripRatioOrDefault(printer);
            (a, b) = SplitMath.multiply(a, b, d, n);
            address scrip = im.scripifiedCert[printer];
            if (step == 0 && scrip != address(0)) {
                uint256 supply = ICyberScrip(scrip).totalSupply();
                uint256 redeemable = Math.mulDiv(supply, b, a);
                if (redeemable > assets || (supply != 0 && redeemable == 0)) revert SplitMath.InsolventVault();
            }
            if (step == 3) {
                if (scrip != address(0)) IM.setScripRatio(printer, a, b);
                pool.vaultEpoch = nextEpoch;
                pool.totalAssetsWad = assets;
                pool.totalNominalShares = assets;
                pool.lossIndex = ProportionalVaultMath.ONE;
                pool.lossScale = 0;
            }
            return assets;
        }

        IM.CertScripState storage position = im.certScripStates[printer][id];
        uint256 oldClaim = IM._vaultSharesOf(printer, id);
        uint256 claim = SplitMath.scale(oldClaim, n, d);
        uint256 maximum =
            position.vaultEpoch == pool.vaultEpoch ? SplitMath.scale(position.maxUnitsRepresented, n, d) : 0;
        if (step == 2) {
            uint256 claimRemainder = mulmod(oldClaim, n, d);
            uint256 maxRemainder =
                position.vaultEpoch == pool.vaultEpoch ? mulmod(position.maxUnitsRepresented, n, d) : 0;
            if (claimRemainder != 0 || maxRemainder != 0) {
                emit VaultRemainder(printer, id, claimRemainder, maxRemainder, d);
            }
            // The live pool keeps its old epoch until every lot is staged. Views skip staged positions.
            position.vaultEpoch = nextEpoch;
            position.lossIndex = ProportionalVaultMath.ONE;
            position.lossScale = 0;
            position.vaultNominalShares = claim;
            position.maxUnitsRepresented = maximum;
        }
        return claim;
    }
}
