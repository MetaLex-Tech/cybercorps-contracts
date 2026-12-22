// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Math} from "openzeppelin-contracts/utils/math/Math.sol";

/// @dev Floor once per lot at the underlying 18-decimal precision. Callers report remainders in units of 1/d wei.
library SplitMath {
    error InvalidRatio();
    error InsolventVault();

    function scale(uint256 amount, uint256 n, uint256 d) internal pure returns (uint256) {
        if (n == 0 || d == 0 || n == d) revert InvalidRatio();
        return Math.mulDiv(amount, n, d);
    }

    function _gcd(uint256 a, uint256 b) private pure returns (uint256) {
        while (b != 0) (a, b) = (b, a % b);
        return a;
    }

    function multiply(uint256 a, uint256 b, uint256 n, uint256 d) internal pure returns (uint256, uint256) {
        if (a == 0 || b == 0 || n == 0 || d == 0) revert InvalidRatio();
        uint256 g = _gcd(a, b);
        a /= g;
        b /= g;
        g = _gcd(n, d);
        n /= g;
        d /= g;
        g = _gcd(a, d);
        a /= g;
        d /= g;
        g = _gcd(b, n);
        return (a * (n / g), (b / g) * d);
    }
}
