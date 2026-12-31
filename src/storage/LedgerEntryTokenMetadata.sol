// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import "./LedgerEntryTokenStorage.sol";

/// @dev Linked separately so register enforcement and metadata can both fit under EIP-170.
library LedgerEntryTokenMetadata {
    // URI storage functionality
    function tokenURI(uint256 tokenId) external view returns (string memory) {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        RestrictiveLegend[] memory certLegend = getEffectiveRestrictiveLegends(tokenId);
        ICyberCorp corp = ICyberCorp(IIssuanceManager(s.issuanceManager).CORP());
        CertificateDetails memory effectiveDetails = LedgerEntryTokenStorage.getCertificateDetails(tokenId);

        // Get registry and agreementId from first endorsement if it exists
        address registry = address(0);
        bytes32 agreementId = bytes32(0);
        if (s.endorsements[tokenId].length > 0) {
            Endorsement memory firstEndorsement = s.endorsements[tokenId][0];
            registry = firstEndorsement.registry;
            agreementId = firstEndorsement.agreementId;
        }

        return IUriBuilder(IIssuanceManager(s.issuanceManager).uriBuilder()).buildCertificateUri(
            corp.cyberCORPName(),
            corp.cyberCORPType(),
            corp.cyberCORPJurisdiction(),
            corp.cyberCORPContactDetails(),
            s.securityType,
            s.securitySeries,
            s.certificateUri,
            certLegend,
            effectiveDetails,
            s.endorsements[tokenId],
            s.owners[tokenId],
            registry,
            agreementId,
            tokenId,
            address(this),
            address(s.extension)
        );
    }

    function _legendArray(uint256 tokenId, bool isDefault) private view returns (string[] storage) {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        if (isDefault) return s.defaultLegend;
        return s.certLegend[tokenId];
    }

    /// @dev Tells an indexer that a rendered legend set changed. tokenURI reads the legends live.
    function _emitLegendsChanged(uint256 tokenId, bool isDefault) private {
        if (isDefault) {
            emit ILedgerEntryToken.DefaultLegendsChanged();
            return;
        }
        emit ILedgerEntryToken.CertLegendsChanged(tokenId);
    }

    function addLegend(uint256 tokenId, bool isDefault, string memory newLegend) external {
        _legendArray(tokenId, isDefault).push(newLegend);
        _emitLegendsChanged(tokenId, isDefault);
    }

    function removeLegendAt(uint256 tokenId, bool isDefault, uint256 index) external {
        string[] storage arr = _legendArray(tokenId, isDefault);
        uint256 len = arr.length;
        if (index >= len) revert ILedgerEntryToken.InvalidLegendIndex();

        // Move the last element to the index being removed (if it's not the last element)
        // and then pop the last element
        uint256 lastIndex = len - 1;
        if (index != lastIndex) {
            string memory lastLegend = arr[lastIndex];
            arr[index] = lastLegend;
        }
        arr.pop();
        _emitLegendsChanged(tokenId, isDefault);
    }

    function _restrictiveLegendArray(uint256 tokenId, bool isDefault)
        private
        view
        returns (RestrictiveLegend[] storage)
    {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        if (isDefault) return s.defaultLegendsV2;
        return s.certLegendsV2[tokenId];
    }

    function addRestrictiveLegend(uint256 tokenId, bool isDefault, RestrictiveLegend memory newLegend) external {
        _restrictiveLegendArray(tokenId, isDefault).push(newLegend);
        _emitLegendsChanged(tokenId, isDefault);
    }

    function removeRestrictiveLegendAt(uint256 tokenId, bool isDefault, uint256 index) external {
        RestrictiveLegend[] storage arr = _restrictiveLegendArray(tokenId, isDefault);
        uint256 len = arr.length;
        if (index >= len) revert ILedgerEntryToken.InvalidLegendIndex();

        uint256 lastIndex = len - 1;
        if (index != lastIndex) {
            arr[index] = arr[lastIndex];
        }
        arr.pop();
        _emitLegendsChanged(tokenId, isDefault);
    }

    function getEffectiveRestrictiveLegends(uint256 tokenId)
        internal
        view
        returns (RestrictiveLegend[] memory legends)
    {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        if (s.certLegendsV2[tokenId].length > 0) {
            RestrictiveLegend[] storage storedLegends = s.certLegendsV2[tokenId];
            legends = new RestrictiveLegend[](storedLegends.length);
            for (uint256 i = 0; i < storedLegends.length; i++) {
                legends[i] = storedLegends[i];
            }
        } else {
            string[] storage legacyLegends = s.certLegend[tokenId];
            legends = new RestrictiveLegend[](legacyLegends.length);
            for (uint256 i = 0; i < legacyLegends.length; i++) {
                legends[i] = RestrictiveLegend({
                    restrictionType: RestrictionType.Custom,
                    title: "",
                    text: legacyLegends[i],
                    jurisdiction: "",
                    referenceId: bytes32(0),
                    effectiveTimestamp: 0,
                    expirationTimestamp: 0,
                    active: true,
                    data: ""
                });
            }
        }
    }

    function initializeMetadata(string[] memory legends, string memory uri, bytes memory data) external {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        s.defaultLegend = legends;
        s.certificateUri = uri;
        s.seriesData = data;
    }
    /// @dev Rewrites only the Rule 144(d)(3) tacking anchor in the cert's FundInterestData, then writes
    /// it back through the same reserved-units invariant.

    function updateTackedFromAcquisitionDate(uint256 tokenId, uint64 ts) external {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        if (s.capitalizationManager != address(0)) {
            ICapitalizationHook(s.capitalizationManager).requireUnlocked(address(this));
        }
        address ext = s.extension;
        if (ext == address(0) || !ICertificateExtension(ext).supportsExtensionType(FUND_INTEREST_EXTENSION_TYPE)) {
            revert ILedgerEntryToken.ExtensionTypeNotSupported();
        }
        CertificateDetails memory details = LedgerEntryTokenStorage.getActiveCertificateDetails(tokenId);
        details.extensionData = IFundInterestExtension(ext).withTackedFrom(details.extensionData, ts);
        if (details.unitsRepresented < s.unitsReserved[tokenId]) revert ILedgerEntryToken.ExceedsAvailableUnits();
        s.certificateDetails[tokenId] = details;
        emit ILedgerEntryToken.CertificateDetailsUpdated(tokenId);
    }

    /// @dev Idempotent migration for tokens minted before acquisitionTimestamp became a base field: copies each
    /// live token's FundInterestExtensionV3 acquisitionDate into the base mapping over [startIndex, +count).
    /// Permissionless; already-set tokens skipped; no-op on non-FUND_INTEREST printers. Batch over the supply.
    function backfillAcquisitionTimestamp(uint256 startIndex, uint256 count) external {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        address ext = s.extension;
        if (ext == address(0) || !ICertificateExtension(ext).supportsExtensionType(FUND_INTEREST_EXTENSION_TYPE)) {
            return;
        }
        ILedgerEntryToken self = ILedgerEntryToken(address(this)); // delegatecalled: address(this) is the printer
        uint256 supply = self.totalSupply();
        uint256 end = startIndex + count;
        if (end > supply) end = supply;
        for (uint256 i = startIndex; i < end; i++) {
            uint256 tokenId = self.tokenByIndex(i); // live tokens only (burned excluded)
            if (s.acquisitionTimestamp[tokenId] != 0) continue;
            bytes memory data = s.certificateDetails[tokenId].extensionData;
            if (data.length == 0) continue;
            uint64 acq = IFundInterestExtension(ext).acquisitionDate(data);
            if (acq != 0) s.acquisitionTimestamp[tokenId] = acq;
        }
    }

    /// @dev Endorsement push + event for LedgerEntryToken.addEndorsement (the auth check stays in the printer).
    function recordEndorsement(uint256 tokenId, Endorsement memory newEndorsement) external {
        _recordEndorsement(tokenId, newEndorsement);
    }

    /// @dev Builds a secondary-market endorsement (endorsee/name left blank; registry cleared) and records it.
    /// Mirrors the tuple the IssuanceManager used to assemble before proxying to addEndorsement.
    function endorseCertificate(uint256 tokenId, address endorser, bytes memory signature, bytes32 agreementId)
        external
    {
        _recordEndorsement(
            tokenId,
            Endorsement({
                endorser: endorser,
                timestamp: block.timestamp,
                signatureHash: signature,
                registry: address(0),
                agreementId: agreementId,
                endorsee: address(0),
                endorseeName: ""
            })
        );
    }

    function _recordEndorsement(uint256 tokenId, Endorsement memory newEndorsement) private {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        s.endorsements[tokenId].push(newEndorsement);
        emit ILedgerEntryToken.CertificateEndorsed(
            tokenId,
            newEndorsement.endorser,
            newEndorsement.endorsee,
            newEndorsement.endorseeName,
            newEndorsement.registry,
            newEndorsement.agreementId,
            s.endorsements[tokenId].length - 1,
            block.timestamp
        );
    }

    /// @notice Admin migration helper for a legacy custody counter that is still zero.
    /// @dev Initialize every legacy holder before minting or transferring to them; a partial
    /// nonzero counter cannot be repaired here. The unique total is complete only after all
    /// legacy holders have been initialized. Reads custody, not legal ownership.
    function initializeHolderCount(address holder) external {
        LedgerEntryTokenStorage.CyberCertStorage storage s = LedgerEntryTokenStorage.cyberCertStorage();
        if (s.holderTokenCount[holder] != 0) revert ILedgerEntryToken.HolderCountAlreadyInitialized();
        uint256 balance = ILedgerEntryToken(address(this)).balanceOf(holder);
        if (balance == 0) return;
        s.holderTokenCount[holder] = balance;
        s.uniqueHolderCount++;
        emit ILedgerEntryToken.HolderCountInitialized(holder, balance);
    }
}
