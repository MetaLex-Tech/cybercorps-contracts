// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

// Test-only bridge. Compile in the disposable project created by tools/compare.py.
import {PaymentAgreementFinalizer} from "../src/PaymentAgreementFinalizer.sol";
import {IDealManager} from "../src/interfaces/IDealManager.sol";
import {ProportionalVaultMath} from "../src/libs/ProportionalVaultMath.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {KillSwitchCondition} from "../src/libs/conditions/secondary/KillSwitchCondition.sol";
import {IssuanceManagerStorage} from "../src/storage/IssuanceManagerStorage.sol";
import {Test} from "forge-std/Test.sol";

contract CompareMath is Test {
    function testLeanFee() public {
        PaymentAgreementFinalizer f = new PaymentAgreementFinalizer(address(99), address(this), address(2), 100);
        uint256[6][] memory rows = abi.decode(vm.readFileBinary("test/res/fee.bin"), (uint256[6][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[6] memory r = rows[i];
            (bool ok, bytes memory data) = address(f)
                .staticcall(abi.encodeCall(f.computeFee, (r[0], uint16(r[1]), address(1), address(uint160(r[2])))));
            assertEq(ok, r[3] == 1);
            if (ok) assertEq(data, abi.encode(r[4], r[5]));
            else assertEq(data, abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        }
    }

    function balance(uint256 amount, uint256 current, uint256 snapshot, uint256 diff) external pure returns (uint256) {
        return ProportionalVaultMath.balance(amount, current, snapshot, diff);
    }

    function reduce(uint256 m, uint256 s, uint256 r, uint256 p) external pure returns (uint256, uint256) {
        return ProportionalVaultMath.reduce(m, s, r, p);
    }

    function testLeanBalance() public view {
        uint256[6][] memory rows = abi.decode(vm.readFileBinary("test/res/balance.bin"), (uint256[6][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[6] memory r = rows[i];
            (bool ok, bytes memory data) =
                address(this).staticcall(abi.encodeCall(this.balance, (r[0], r[1], r[2], r[3])));
            assertEq(ok, r[4] == 1);
            if (ok) assertEq(data, abi.encode(r[5]));
            else assertEq(data, abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        }
    }

    function testLeanReduce() public view {
        uint256[7][] memory rows = abi.decode(vm.readFileBinary("test/res/reduce.bin"), (uint256[7][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[7] memory r = rows[i];
            (bool ok, bytes memory data) =
                address(this).staticcall(abi.encodeCall(this.reduce, (r[0], r[1], r[2], r[3])));
            assertEq(ok, r[4] == 1);
            if (ok) assertEq(data, abi.encode(r[5], r[6]));
            else assertEq(data, abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        }
    }
}

contract CompareVault is Test {
    address internal constant PRINTER = address(91);

    function perform(uint256 op, uint256 id, uint256 n) external {
        if (op == 0) IssuanceManagerStorage._depositCertScripUnits(PRINTER, id, n);
        else if (op == 1) IssuanceManagerStorage._withdrawCertScripUnits(PRINTER, id, n);
        else IssuanceManagerStorage._withdrawVaultAssets(PRINTER, n);
    }

    function testLeanVaultSequence() public {
        uint256[11][] memory rows = abi.decode(vm.readFileBinary("test/res/vault.bin"), (uint256[11][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[11] memory r = rows[i];
            (bool ok,) = address(this).call(abi.encodeCall(this.perform, (r[0], r[1], r[2])));
            assertEq(ok, r[3] == 1);
            (uint256 assets, uint256 nominal) = IssuanceManagerStorage.getCertScripUnitVault(PRINTER);
            assertEq(assets, r[4]);
            assertEq(nominal, r[5]);
            IssuanceManagerStorage.CertScripUnitPool storage pool =
                IssuanceManagerStorage.issuanceManagerStorage().certScripUnitPools[PRINTER];
            assertEq(pool.lossIndex, r[6]);
            assertEq(pool.lossScale, r[7]);
            uint256 total;
            for (uint256 j; j < 3; ++j) {
                uint256 claim = IssuanceManagerStorage._assetsOfVaultPosition(PRINTER, j);
                assertEq(claim, r[8 + j]);
                total += claim;
            }
            assertLe(total, assets);
        }
    }
}

contract CompareAccess is Test {
    uint256 private answer;
    bool private fails;

    function isAuthorized(address) external view returns (uint256) {
        require(!fails, "adapter unavailable");
        return answer;
    }

    function testLeanRoles() public {
        BorgAuth auth = new BorgAuth(address(this));
        address user = address(101);
        uint256[6][] memory rows = abi.decode(vm.readFileBinary("test/res/role.bin"), (uint256[6][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[6] memory r = rows[i];
            auth.updateRole(user, r[0]);
            auth.setRoleAdapter(r[1], r[2] == 0 ? address(0) : address(this));
            fails = r[2] == 1;
            answer = r[3];
            (bool threshold,) = address(auth).staticcall(abi.encodeCall(auth.onlyRole, (r[1], user)));
            (bool exact,) = address(auth).staticcall(abi.encodeCall(auth.matchRole, (r[1], user)));
            assertEq(threshold, r[4] == 1);
            assertEq(exact, r[5] == 1);
        }
    }
}

contract CompareSwitch is Test {
    bytes32 private constant ID = bytes32(uint256(1));

    function command(KillSwitchCondition s, uint256 op, uint256 replacement) private pure returns (bytes memory) {
        if (op == 0) return abi.encodeCall(s.raiseKill, ());
        if (op == 1) return abi.encodeCall(s.proposeLower, ());
        if (op == 2) return abi.encodeCall(s.confirmLower, ());
        if (op == 3) return abi.encodeCall(s.raiseSettlementKill, (ID));
        if (op == 4) return abi.encodeCall(s.proposeSettlementLower, (ID));
        if (op == 5) return abi.encodeCall(s.confirmSettlementLower, (ID));
        return abi.encodeCall(s.rotateAdmin, (address(uint160(replacement))));
    }

    function testLeanSwitchSequence() public {
        KillSwitchCondition s = new KillSwitchCondition(address(101), address(102));
        uint256[11][] memory rows = abi.decode(vm.readFileBinary("test/res/switch.bin"), (uint256[11][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[11] memory r = rows[i];
            bytes memory data = command(s, r[0], r[2]);
            vm.prank(address(uint160(r[1])));
            (bool ok,) = address(s).call(data);
            assertEq(ok, r[3] == 1);
            assertEq(uint160(s.metalexAdmin()), r[4]);
            assertEq(uint160(s.legionAdmin()), r[5]);
            assertEq(s.killed(), r[6] == 1);
            assertEq(uint160(s.lowerProposer()), r[7]);
            assertEq(s.settlementKilled(ID), r[8] == 1);
            assertEq(uint160(s.settlementLowerProposer(ID)), r[9]);
            assertEq(s.checkCondition(IDealManager(address(0)), 0, 0, ID), r[10] == 1);
            assertEq(s.checkCondition(IDealManager(address(0)), 0, 0, 0), r[6] == 0);
        }
    }
}
