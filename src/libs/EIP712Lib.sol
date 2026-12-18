/*    .o.
     .888.
    .8"888.
   .8' `888.
  .88ooo8888.
 .8'     `888.
 o88o     o8888o



 ooo        ooooo               .             ooooo                  ooooooo  ooooo
 `88.       .888'             .o8             `888'                   `8888    d8'
  888b     d'888   .ooooo.  .o888oo  .oooo.    888          .ooooo.     Y888..8P
  8 Y88. .P  888  d88' `88b   888   `P  )88b   888         d88' `88b     `8888'
  8  `888'   888  888ooo888   888    .oP"888   888         888ooo888    .8PY888.
  8    Y     888  888    .o   888 . d8(  888   888       o 888    .o   d8'  `888b
 o8o        o888o `Y8bod8P'   "888" `Y888""8o o888ooooood8 `Y8bod8P' o888o  o88888o



   .oooooo.                .o8                            .oooooo.
  d8P'  `Y8b              "888                           d8P'  `Y8b
 888          oooo    ooo  888oooo.   .ooooo.  oooo d8b 888           .ooooo.  oooo d8b oo.ooooo.
 888           `88.  .8'   d88' `88b d88' `88b `888""8P 888          d88' `88b `888""8P  888' `88b
 888            `88..8'    888   888 888ooo888  888     888          888   888  888      888   888
 `88b    ooo     `888'     888   888 888    .o  888     `88b    ooo  888   888  888      888   888 .o.
  `Y8bood8P'      .8'      `Y8bod8P' `Y8bod8P' d888b     `Y8bood8P'  `Y8bod8P' d888b     888bod8P' Y8P
              .o..P'                                                                     888
              `Y8P'                                                                     o888o
 _______________________________________________________________________________________________________

 All software, documentation and other files and information in this repository (collectively, the "Software")
 are copyright MetaLeX Labs, Inc., a Delaware corporation.

 All rights reserved.

 The Software is proprietary and shall not, in part or in whole, be used, copied, modified, merged, published,
 distributed, transmitted, sublicensed, sold, or otherwise used in any form or by any means, electronic or
 mechanical, including photocopying, recording, or by any information storage and retrieval system,
 except with the express prior written permission of the copyright holder.*/

pragma solidity ^0.8.28;

import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "openzeppelin-contracts/utils/cryptography/MessageHashUtils.sol";
import {SignatureChecker} from "openzeppelin-contracts/utils/cryptography/SignatureChecker.sol";

/// @title EIP712Lib
/// @notice Shared EIP-712 signature checks. Each consumer gives its own domain name, version and
/// `structHash`. The library builds the digest and checks the signer by ECDSA or ERC-1271.
/// @dev The library builds the domain separator itself. OZ's `EIP712` binds it to constructor immutables,
/// and the delegatecalled linked libraries here need a per-consumer name and the proxy address.
library EIP712Lib {
    bytes32 constant EIP712_DOMAIN_TYPEHASH = keccak256(
        "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
    );

    /// @notice Verifies `signature` over the EIP-712 typed data for the given domain and `structHash`.
    /// @param name Domain name (per consumer, e.g. "RoundManager" / "DealManager")
    /// @param version Domain version
    /// @param verifyingContract Domain verifyingContract (pass `address(this)` from a delegatecalled lib)
    /// @param signer Expected signer address
    /// @param structHash EIP-712 hashStruct of the message the consumer built
    /// @param signature Signature bytes
    /// @return success True if `signer` signed the typed data
    function verifySignature(
        string memory name,
        string memory version,
        address verifyingContract,
        address signer,
        bytes32 structHash,
        bytes memory signature
    ) internal view returns (bool success) {
        return isValidSignatureNow(signer, hashTypedData(name, version, verifyingContract, structHash), signature);
    }

    /// @notice True if `signature` is valid for `signer` over `digest` at this block.
    /// @dev The code at `signer` selects the check:
    /// - No code: ECDSA.
    /// - EIP-7702 delegation (0xef0100): ECDSA, then ERC-1271. The call runs the delegate's code on the
    ///   account, and that code cannot reject the account's own key.
    /// - Other code: ERC-1271 only. This includes an account that turned off its ECDSA key under EIP-7851
    ///   (0xef0101). Its old key fails here with or without EIP-8151.
    /// Returns false, and does not revert, for a malformed signature or for code without ERC-1271.
    /// An ERC-1271 answer can change, so a stored signature can fail a later check.
    function isValidSignatureNow(address signer, bytes32 digest, bytes memory signature)
        internal
        view
        returns (bool)
    {
        if (_isEIP7702Delegated(signer)) {
            (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
            if (err == ECDSA.RecoverError.NoError && recovered == signer) return true;
        }
        return SignatureChecker.isValidSignatureNow(signer, digest, signature);
    }

    function _isEIP7702Delegated(address account) private view returns (bool) {
        return isEIP7702Designator(account.code);
    }

    /// @notice True if `code` is an EIP-7702 delegation: 0xef0100 followed by the 20-byte delegate address.
    /// @dev False for the EIP-7851 form, 0xef0101 followed by the delegate address. That account turned off its
    /// ECDSA key.
    function isEIP7702Designator(bytes memory code) internal pure returns (bool) {
        return code.length == 23 && bytes3(code) == 0xef0100;
    }

    /// @notice The EIP-712 digest that a signer signs for `structHash` in the given domain.
    function hashTypedData(string memory name, string memory version, address verifyingContract, bytes32 structHash)
        internal
        view
        returns (bytes32)
    {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(name)),
                keccak256(bytes(version)),
                block.chainid,
                verifyingContract
            )
        );
        return MessageHashUtils.toTypedDataHash(domainSeparator, structHash);
    }
}
