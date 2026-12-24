// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {CyberAgreementRegistry} from "../../src/CyberAgreementRegistry.sol";

/// @notice The two registry templates of one founder pack, given by the caller.
/// @dev The values are arguments and not constants of this repository on purpose.
///   `createTemplate` is permissionless and a template id is the hash of its title,
///   so a title that is public before its registration can be taken by anybody.
struct MetaDAOPack {
    string segCoTitle;
    string segCoUri;
    string boardConsentTitle;
    string boardConsentUri;
    string[] globalFields;
}

/// @notice Registers a pack's two templates, or reuses an id only when it already
///   holds the same schema (the rule of `CreditFacilityTemplates`, for any pack).
library MetaDAOPackTemplates {
    error TemplateSchemaMismatch(bytes32 templateId);
    error InvalidPack(string reason);

    function id(string memory title) internal pure returns (bytes32) {
        return keccak256(bytes(title));
    }

    /// @notice The party fields of every MetaDAO founder pack.
    function partyFields() internal pure returns (string[] memory fields) {
        fields = new string[](2);
        fields[0] = "name";
        fields[1] = "contactDetails";
    }

    /// @notice Refuses a pack that is incomplete. A registered template cannot be
    ///   changed, so a blank or repeated value would use up its title.
    function check(MetaDAOPack memory pack) internal pure {
        if (bytes(pack.segCoTitle).length == 0 || bytes(pack.boardConsentTitle).length == 0) {
            revert InvalidPack("blank title");
        }
        if (id(pack.segCoTitle) == id(pack.boardConsentTitle)) revert InvalidPack("same title twice");
        if (!_isIpfs(pack.segCoUri) || !_isIpfs(pack.boardConsentUri)) revert InvalidPack("URI is not ipfs://<cid>");
        if (id(pack.segCoUri) == id(pack.boardConsentUri)) revert InvalidPack("same URI twice");
        uint256 count = pack.globalFields.length;
        if (count == 0) revert InvalidPack("no global fields");
        for (uint256 i = 0; i < count; i++) {
            if (bytes(pack.globalFields[i]).length == 0) revert InvalidPack("blank global field");
            for (uint256 j = i + 1; j < count; j++) {
                if (id(pack.globalFields[i]) == id(pack.globalFields[j])) {
                    revert InvalidPack("same global field twice");
                }
            }
        }
    }

    function ensureBoth(address registry, MetaDAOPack memory pack) internal {
        check(pack);
        ensure(registry, pack.segCoTitle, pack.segCoUri, pack.globalFields);
        ensure(registry, pack.boardConsentTitle, pack.boardConsentUri, pack.globalFields);
    }

    /// @return created true when this call registered the template, false when an
    ///   identical registration was reused.
    function ensure(address registry, string memory title, string memory uri, string[] memory globalFields)
        internal
        returns (bool created)
    {
        bytes32 templateId = id(title);
        string[] memory parties = partyFields();
        (string memory existingUri,) = CyberAgreementRegistry(registry).templates(templateId);
        if (bytes(existingUri).length == 0) {
            CyberAgreementRegistry(registry).createTemplate(templateId, title, uri, globalFields, parties);
            return true;
        }
        (string memory rUri, string memory rTitle, string[] memory rGlobal, string[] memory rParty) =
            CyberAgreementRegistry(registry).getTemplateDetails(templateId);
        if (
            keccak256(abi.encode(rUri, rTitle, rGlobal, rParty))
                != keccak256(abi.encode(uri, title, globalFields, parties))
        ) {
            revert TemplateSchemaMismatch(templateId);
        }
        return false;
    }

    /// @dev "ipfs://" and at least the 46 characters of the shortest CID.
    function _isIpfs(string memory uri) private pure returns (bool) {
        bytes memory value = bytes(uri);
        if (value.length < 53) return false;
        bytes memory prefix = "ipfs://";
        for (uint256 i = 0; i < prefix.length; i++) {
            if (value[i] != prefix[i]) return false;
        }
        return true;
    }
}
