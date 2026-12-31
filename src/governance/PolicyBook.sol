// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CorporateActions as Actions} from "./CorporateActions.sol";

/// @dev A company's rules, and the versions that open approvals depend on. Linked into GovernanceManager.
library PolicyBook {
    struct Book {
        mapping(Actions.Kind => mapping(uint128 => bytes)) rules;
        // Counters only increase. An approval stores the sum of those it relies on.
        mapping(Actions.Kind => uint256) kindEpoch;
        mapping(uint256 => uint256) classEpoch;
        uint256 authorityEpoch;
        uint256 bodyEpoch;
        mapping(Actions.Kind => mapping(uint128 => uint256)) scopeEpoch;
    }

    error InvalidConfiguration();

    event PolicyChanged(
        Actions.Kind indexed kind, uint128 indexed scope, bytes32 previous, bytes32 current, uint256 epoch
    );

    function set(Book storage b, Actions.Kind kind, uint128 scope, Actions.Policy memory policy, uint256 epoch)
        external
    {
        _set(b, kind, scope, policy, epoch);
    }

    function _set(Book storage b, Actions.Kind kind, uint128 scope, Actions.Policy memory policy, uint256 epoch)
        private
    {
        if (scope != 0 && kind != Actions.Kind.ClassCap && kind != Actions.Kind.SeriesCap && kind != Actions.Kind.Split)
        {
            revert InvalidConfiguration();
        }
        Actions.validate(kind, policy);
        bytes memory next = abi.encode(policy);
        emit PolicyChanged(kind, scope, keccak256(b.rules[kind][scope]), keccak256(next), epoch);
        b.rules[kind][scope] = next;
    }

    /// @notice Replace a list of rules together. Any invalid entry reverts the whole change.
    function change(Book storage b, bytes calldata data, uint256 epoch) external {
        Actions.PolicyChange[] memory changes = abi.decode(data, (Actions.PolicyChange[]));
        if (changes.length == 0 || changes.length > 32) revert InvalidConfiguration();
        for (uint256 i; i < changes.length; ++i) {
            Actions.PolicyChange memory c = changes[i];
            // Two versions of one rule would leave the approved result unclear.
            for (uint256 j; j < i; ++j) {
                if (c.kind == changes[j].kind && c.scope == changes[j].scope) revert InvalidConfiguration();
            }
            _set(b, c.kind, c.scope, c.policy, epoch);
            if (c.kind == Actions.Kind.ReplaceBody) ++b.bodyEpoch;
            else ++b.kindEpoch[c.kind];
        }
    }

    /// @notice Read the policy configured for `(kind, scope)`, falling back to scope 0.
    function read(Book storage b, Actions.Kind kind, uint128 scope) external view returns (Actions.Policy memory) {
        if (b.rules[kind][scope].length == 0) scope = 0;
        if (b.rules[kind][scope].length == 0) revert InvalidConfiguration();
        return abi.decode(b.rules[kind][scope], (Actions.Policy));
    }

    /// @notice Version of the board, rule and classes that an approval for this action relies on.
    /// @dev Every term only increases, so the sum changes if and only if one of them changes.
    function version(Book storage b, Actions.Kind kind, uint128 scope, uint256 classA, uint256 classB)
        external
        view
        returns (uint256 epoch)
    {
        // Only a new board or a new election rule may cancel an election.
        if (kind == Actions.Kind.ReplaceBody) return b.bodyEpoch;
        epoch = b.authorityEpoch + b.kindEpoch[kind] + b.classEpoch[classA] + b.classEpoch[classB];
        if (kind == Actions.Kind.ClassCap || kind == Actions.Kind.SeriesCap) {
            epoch += b.scopeEpoch[kind][scope];
        } else if (kind == Actions.Kind.Split) {
            // A split can carry a cap change under the cap rule.
            epoch += b.kindEpoch[Actions.Kind.ClassCap] + b.scopeEpoch[Actions.Kind.ClassCap][scope];
        }
    }

    /// @notice Cancel what relied on the state that an executed action changed.
    function invalidate(Book storage b, Actions.Kind kind, uint128 scope, uint256 classA, uint256 classB)
        external
        returns (bool bumpGlobal)
    {
        if (kind == Actions.Kind.ClassCap || kind == Actions.Kind.SeriesCap) {
            ++b.scopeEpoch[kind][scope];
            return false;
        }
        if (
            kind == Actions.Kind.CreatePrinter || kind == Actions.Kind.ReplaceBody
                || kind == Actions.Kind.PreapproveCertificates
        ) return false;
        if (kind == Actions.Kind.Upgrade) {
            // New code can change the meaning of any approval. Elections still survive.
            ++b.authorityEpoch;
        } else if (kind == Actions.Kind.Policy || kind == Actions.Kind.DefineClass) {
            // Competing rule changes and class IDs were approved against the replaced state.
            ++b.kindEpoch[kind];
        } else if (kind != Actions.Kind.DefineSeries) {
            if (classA != 0) ++b.classEpoch[classA];
            if (classB != 0) ++b.classEpoch[classB];
        }
        return true;
    }
}
