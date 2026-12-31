// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager} from "../CapitalizationManager.sol";

/// @dev Histories coalesce writes within a timestamp. Only closed timestamps may be used for voting.
library Voting {
    enum Basis {
        Units,
        Direct,
        Converted
    }

    struct Scope {
        bool series;
        uint128 id;
    }

    struct Requirement {
        bytes32 group;
        Scope[] scopes;
        Basis basis;
        uint128 targetClass;
        uint64 numerator;
        uint64 denominator;
        bool strict;
    }

    struct Rate {
        Scope scope;
        bytes32 matter;
        bytes32 group;
        uint64 numerator;
        uint64 denominator;
    }

    struct Point {
        uint64 time;
        uint256 value;
    }

    uint256 internal constant MAX_VOTING_PRINTERS = 64;

    struct Book {
        address[] printers;
        mapping(address => Point[]) membership;
        mapping(address => mapping(address => Point[])) balances;
        mapping(bytes32 => Point[]) rates;
        uint256 defaultCount;
        mapping(address => bool) tracked;
    }

    struct Line {
        address printer;
        uint256 multiplier;
    }

    struct Tally {
        bytes32 ruleHash;
        uint256 scale;
        uint256 eligible;
        uint256 affirmative;
        uint64 numerator;
        uint64 denominator;
        bool strict;
        Line[] lines;
    }

    error InvalidRule();
    error UnsupportedPrecision();
    error InvalidScope();
    error TooManyPrinters();

    event VotingRateChanged(bytes32 indexed key, uint64 numerator, uint64 denominator);

    function _push(Point[] storage history, uint256 value) private {
        uint256 n = history.length;
        if (n != 0 && history[n - 1].time == block.timestamp) history[n - 1].value = value;
        else history.push(Point(uint64(block.timestamp), value));
    }

    function at(Point[] storage history, uint64 time) internal view returns (uint256) {
        uint256 lo;
        uint256 hi = history.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (history[mid].time <= time) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : history[lo - 1].value;
    }

    function _change(Point[] storage history, uint256 removed, uint256 added) private {
        if (removed == added) return;
        uint256 n = history.length;
        uint256 old = n == 0 ? 0 : history[n - 1].value;
        _push(history, old - removed + added);
    }

    // address(0) indexes the eligible supply. Excluded owners are mapped to zero before this call.
    // Printers join the active voting list lazily on their first non-zero eligible balance so empty
    // or unused certificate types do not consume voting-printer slots.
    function checkpoint(Book storage b, address printer, address from, uint256 oldUnits, address to, uint256 units)
        external
    {
        if (to != address(0) && units != 0 && !b.tracked[printer]) {
            b.tracked[printer] = true;
            b.printers.push(printer);
        }
        if (from != address(0)) _change(b.balances[printer][from], oldUnits, 0);
        if (to != address(0)) _change(b.balances[printer][to], 0, units);
        _change(b.balances[printer][address(0)], from == address(0) ? 0 : oldUnits, to == address(0) ? 0 : units);
    }

    function membership(Book storage b, address printer, uint256 classId, uint256 seriesId) external {
        if (classId == 0 || classId > type(uint128).max || seriesId > type(uint128).max) revert InvalidScope();
        _push(b.membership[printer], classId << 128 | seriesId);
    }

    function setRate(Book storage b, Rate memory r, CapitalizationManager cm) external {
        if (r.denominator == 0 || (r.matter == 0) != (r.group == 0)) revert InvalidRule();
        if (r.scope.series) {
            if (cm.parentClass(r.scope.id) == 0) revert InvalidScope();
        } else {
            (CapitalizationManager.Status status,,,) = cm.classCaps(r.scope.id);
            if (status == CapitalizationManager.Status.Undeclared) revert InvalidScope();
        }
        bytes32 key = keccak256(abi.encode(r.scope, r.matter, r.group));
        if (!r.scope.series && r.matter == 0 && b.rates[key].length == 0) ++b.defaultCount;
        _push(b.rates[key], uint256(r.numerator) << 64 | r.denominator);
        emit VotingRateChanged(key, r.numerator, r.denominator);
    }

    function _rate(Book storage b, uint128 c, uint128 s, bytes32 matter, bytes32 group, uint64 time)
        private
        view
        returns (uint256, uint256)
    {
        uint256 rate;
        if (s != 0) rate = at(b.rates[keccak256(abi.encode(Scope(true, s), matter, group))], time);
        if (rate == 0) rate = at(b.rates[keccak256(abi.encode(Scope(false, c), matter, group))], time);
        if (rate == 0 && s != 0) {
            rate = at(b.rates[keccak256(abi.encode(Scope(true, s), bytes32(0), bytes32(0)))], time);
        }
        if (rate == 0) rate = at(b.rates[keccak256(abi.encode(Scope(false, c), bytes32(0), bytes32(0)))], time);
        if (rate == 0) revert InvalidRule();
        return (rate >> 64, uint64(rate));
    }

    function _weight(
        Book storage b,
        CapitalizationManager cm,
        Requirement memory r,
        bytes32 matter,
        uint128 c,
        uint128 s,
        uint64 time
    ) private view returns (uint256 n, uint256 d) {
        if (r.basis == Basis.Units) return (1, 1);
        if (r.basis == Basis.Direct) return _rate(b, c, s, matter, r.group, time);
        (n, d) = _rate(b, r.targetClass, c == r.targetClass ? s : 0, matter, r.group, time);
        if (c == r.targetClass) return (n, d);
        uint64 num;
        uint64 den;
        if (s != 0) (num, den) = cm.conversionAt(true, s, r.targetClass, time);
        if (den == 0) (num, den) = cm.conversionAt(false, c, r.targetClass, time);
        if (den == 0) revert InvalidRule();
        return (n * num, d * den);
    }

    function validate(Requirement memory r) internal pure {
        if (
            r.group == 0 || r.scopes.length == 0 || r.scopes.length > 16 || r.numerator == 0
                || r.numerator > r.denominator || (r.strict && r.numerator == r.denominator)
                || (r.basis == Basis.Converted) != (r.targetClass != 0)
        ) revert InvalidRule();
        for (uint256 j; j < r.scopes.length; ++j) {
            if (r.scopes[j].id == 0) revert InvalidScope();
        }
    }

    function _includes(Requirement memory r, uint128 c, uint128 s) private pure returns (bool) {
        for (uint256 i; i < r.scopes.length; ++i) {
            Scope memory scope = r.scopes[i];
            if (scope.id == (scope.series ? s : c)) return true;
        }
        return false;
    }

    function _gcd(uint256 a, uint256 b) private pure returns (uint256) {
        while (b != 0) (a, b) = (b, a % b);
        return a;
    }

    /// @dev Snapshot and deduplicate a list of requirements into a proposal's tally list.
    function collect(
        Book storage b,
        Tally[] storage list,
        Requirement[] memory reqs,
        CapitalizationManager cm,
        bytes32 matter,
        uint64 recordDate,
        uint64 checkLatest,
        address proposer
    ) external returns (Requirement[] memory extra, bool holder) {
        uint256 added;
        extra = new Requirement[](reqs.length);
        for (uint256 i; i < reqs.length; ++i) {
            Tally storage t = list.push();
            _snapshot(b, t, reqs[i], cm, matter, recordDate);
            if (
                _weightOf(b, t, proposer, recordDate) != 0
                    && (checkLatest == 0 || _weightOf(b, t, proposer, checkLatest) != 0)
            ) holder = true;
            bool duplicate;
            for (uint256 j; j + 1 < list.length; ++j) {
                if (t.ruleHash == list[j].ruleHash) duplicate = true;
            }
            if (duplicate) list.pop();
            else extra[added++] = reqs[i];
        }
    }

    /// @dev Build one exact common denominator across printers. No per-lot or per-holder rounding.
    function _snapshot(
        Book storage b,
        Tally storage t,
        Requirement memory r,
        CapitalizationManager cm,
        bytes32 matter,
        uint64 time
    ) private {
        validate(r);
        uint256 count = b.printers.length;
        if (count > MAX_VOTING_PRINTERS) revert TooManyPrinters();
        uint256[] memory nums = new uint256[](count);
        uint256[] memory dens = new uint256[](count);
        uint256 scale = 1;
        for (uint256 i; i < count; ++i) {
            uint256 ids = at(b.membership[b.printers[i]], time);
            uint128 c = uint128(ids >> 128);
            uint128 s = uint128(ids);
            if (!_includes(r, c, s)) continue;
            (uint256 n, uint256 d) = _weight(b, cm, r, matter, c, s, time);
            if (n == 0) continue;
            uint256 gcd = _gcd(n, d);
            nums[i] = n / gcd;
            dens[i] = d / gcd;
            scale = scale / _gcd(scale, dens[i]) * dens[i];
            if (scale > type(uint128).max) revert UnsupportedPrecision();
        }
        for (uint256 i; i < count; ++i) {
            if (nums[i] == 0) continue;
            address printer = b.printers[i];
            uint256 multiplier = nums[i] * (scale / dens[i]);
            t.lines.push(Line(printer, multiplier));
            t.eligible += multiplier * at(b.balances[printer][address(0)], time);
        }
        t.scale = scale;
        t.numerator = r.numerator;
        t.denominator = r.denominator;
        t.strict = r.strict;
        t.ruleHash = keccak256(abi.encode(r, time, t.eligible, scale, t.lines));
    }

    function weight(Book storage b, Tally storage t, address holder, uint64 time) external view returns (uint256) {
        return _weightOf(b, t, holder, time);
    }

    function _weightOf(Book storage b, Tally storage t, address holder, uint64 time) private view returns (uint256 total) {
        for (uint256 i; i < t.lines.length; ++i) {
            Line storage line = t.lines[i];
            total += line.multiplier * at(b.balances[line.printer][holder], time);
        }
    }

    function passed(Tally storage t) internal view returns (bool) {
        if (t.eligible == 0) return false;
        // Compare a/b against n/d without multiplying a 256-bit balance by d.
        uint256 q = t.eligible / t.denominator;
        uint256 rem = t.eligible % t.denominator * t.numerator;
        uint256 floor = q * t.numerator + rem / t.denominator;
        if (t.strict || rem % t.denominator != 0) return t.affirmative > floor;
        return t.affirmative >= floor;
    }
}
