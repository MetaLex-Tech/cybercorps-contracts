// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IPaymentAgreementFinalizer} from "../src/interfaces/IPaymentAgreementFinalizer.sol";
import {PaymentAgreementFinalizerTest} from "../test/PaymentAgreementFinalizer.t.sol";
import {CyberAgreementUtils} from "../test/libs/CyberAgreementUtils.sol";

contract ComparePayment is PaymentAgreementFinalizerTest {
    // Keep the call descriptions in memory. Restoring a snapshot resets the
    // EVM state, including storage of the test contract itself.
    struct Call {
        address sender;
        address target;
        bytes data;
    }

    function directVoid(bytes32 id, address who, uint256 key) private view returns (Call memory) {
        bytes memory sig = CyberAgreementUtils.signVoidAgreementTypedData(
            vm, registry.DOMAIN_SEPARATOR(), registry.VOIDSIGNATUREDATA_TYPEHASH(), id, who, key
        );
        return Call(relayer, address(registry), abi.encodeCall(registry.voidContractFor, (id, who, sig)));
    }

    function callsFor(bytes32 id, string[][] memory values) private view returns (Call[12] memory c) {
        address f = address(finalizer);
        bytes memory a = _signRegistry(id, alice, values[0], aliceKey);
        bytes memory b = _signRegistry(id, bob, values[1], bobKey);
        c[1] = Call(alice, f, abi.encodeCall(finalizer.signAgreement, (alice, id, values[0], a, false, "")));
        c[2] = Call(bob, f, abi.encodeCall(finalizer.signAndPay, (bob, id, values[1], b, false, "")));
        c[3] = Call(bob, f, abi.encodeCall(finalizer.signPayAndFinalize, (bob, id, values[1], b, false, "")));
        c[4] = Call(relayer, f, abi.encodeCall(finalizer.finalize, (id)));
        c[5] = Call(alice, f, abi.encodeCall(finalizer.signToVoid, (id, alice)));
        c[6] = Call(bob, f, abi.encodeCall(finalizer.signToVoid, (id, bob)));
        c[7] = Call(alice, f, abi.encodeCall(finalizer.revoke, (id, alice)));
        c[8] = directVoid(id, alice, aliceKey);
        c[9] = directVoid(id, bob, bobKey);
        c[10] = Call(relayer, f, abi.encodeCall(finalizer.refundVoided, (id)));
        c[11] = Call(relayer, f, abi.encodeCall(finalizer.voidExpired, (id)));
    }

    function invoke(Call memory c) private returns (bool ok) {
        vm.prank(c.sender);
        (ok,) = c.target.call(c.data);
    }

    function verifyState(bytes32 id, uint256 payerBefore, uint256[14] memory r) private view {
        IPaymentAgreementFinalizer.PaymentEscrow memory escrow = finalizer.getEscrow(id);
        assertEq(escrow.feeBps, INITIAL_FEE_BPS);
        assertEq(escrow.platformPayable, platformPayable);
        assertEq(uint256(escrow.status), r[5]);
        assertEq(registry.isFinalized(id), r[5] == 3);
        assertEq(registry.hasSigned(id, alice), r[6] == 1);
        assertEq(registry.hasSigned(id, bob), r[7] == 1);
        assertEq(registry.isVoided(id), r[8] == 1);
        assertEq(registry.allPartiesSigned(id), r[6] == 1 && r[7] == 1);
        address[] memory asked = registry.getVoidRequestedBy(id);
        assertEq(asked.length, r[12] + r[13]);
        uint256 fromA;
        uint256 fromB;
        for (uint256 j; j < asked.length; ++j) {
            if (asked[j] == alice) ++fromA;
            if (asked[j] == bob) ++fromB;
        }
        assertEq(fromA, r[12]);
        assertEq(fromB, r[13]);
        assertEq(finalizer.totalEscrowed(address(usdc)), r[9]);
        assertEq(usdc.balanceOf(address(finalizer)), 7 + r[9]);
        assertEq(usdc.balanceOf(vendor), r[10]);
        assertEq(usdc.balanceOf(platformPayable), r[11]);
        assertEq(payerBefore - usdc.balanceOf(bob), r[9] + r[10] + r[11]);
    }

    function testLeanPayment() public {
        uint256[14][] memory rows = abi.decode(vm.readFileBinary("test/res/payment.bin"), (uint256[14][]));
        bytes32 templateId = _createDefaultTemplate();
        vm.prank(bob);
        usdc.approve(address(finalizer), AMOUNT);
        usdc.mint(address(finalizer), 7);
        uint256 payerBefore = usdc.balanceOf(bob);
        uint256 initial = vm.snapshotState();
        uint256 proposal;
        uint256 prefix;
        bytes32 id;
        Call[12] memory commands;
        for (uint256 i; i < rows.length; ++i) {
            uint256[14] memory r = rows[i];
            if (i == 0 || r[0] != rows[i - 1][0]) {
                assertTrue(vm.revertToState(initial));
                vm.warp(1);
                IPaymentAgreementFinalizer.ProposeParams memory params =
                    _twoPartyParams(templateId, 11, vendor, bob, r[0]);
                vm.prank(alice);
                id = finalizer.proposePaidAgreement(params);
                commands = callsFor(id, params.partyValues);
                vm.prank(finalizerOwner);
                finalizer.setFeeConfig(1000, carol);
                proposal = vm.snapshotState();
            }
            if (r[3] == 1) {
                assertTrue(vm.revertToState(proposal));
                vm.warp(r[1] > 100 ? 100 : r[1]);
                // Replay a shortest path to this model state. Each byte is
                // an action. Bit 4 marks calls that happen after expiry.
                for (uint256 path = r[2]; path > 0; path >>= 8) {
                    if ((path & 16) != 0) vm.warp(101);
                    assertTrue(invoke(commands[path & 15]), "prefix failed");
                }
                vm.warp(r[1]);
                prefix = vm.snapshotState();
            } else {
                assertEq(rows[i - 1][2], r[2]);
                assertTrue(vm.revertToState(prefix));
            }
            assertEq(invoke(commands[r[3]]), r[4] == 1, vm.toString(i));
            verifyState(id, payerBefore, r);
        }
    }

    function testLeanPooled() public {
        vm.warp(1);
        bytes32 templateId = _createDefaultTemplate();
        vm.prank(bob);
        usdc.approve(address(finalizer), type(uint256).max);
        usdc.mint(address(finalizer), 7);
        uint256 payerBefore = usdc.balanceOf(bob);
        uint256 otherBefore = usdc.balanceOf(carol);
        uint16[5] memory fees = [INITIAL_FEE_BPS, 37, 100, 0, 1000];
        uint256[5] memory prices = [AMOUNT, AMOUNT + 1, 100, 12345, 11];
        address[5] memory platforms = [platformPayable, carol, platformPayable, carol, vendor];
        bytes32[5] memory ids;
        Call[12][5] memory commands;
        for (uint256 i; i < 5; ++i) {
            vm.prank(finalizerOwner);
            finalizer.setFeeConfig(fees[i], platforms[i]);
            IPaymentAgreementFinalizer.ProposeParams memory params =
                _twoPartyParams(templateId, 30 + i, vendor, bob, 100);
            params.paymentAmount = prices[i];
            params.maxFeeBps = 1000;
            vm.prank(alice);
            ids[i] = finalizer.proposePaidAgreement(params);
            commands[i] = callsFor(ids[i], params.partyValues);
        }
        vm.prank(finalizerOwner);
        finalizer.setFeeConfig(777, dave);
        uint256[14][] memory rows = abi.decode(vm.readFileBinary("test/res/pooled.bin"), (uint256[14][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[14] memory r = rows[i];
            vm.warp(r[2]);
            assertEq(invoke(commands[r[0]][r[1]]), r[3] == 1, vm.toString(i));
            assertEq(finalizer.totalEscrowed(address(usdc)), r[4]);
            assertEq(usdc.balanceOf(address(finalizer)), r[5]);
            assertEq(usdc.balanceOf(vendor), r[6]);
            assertEq(usdc.balanceOf(platformPayable), r[7]);
            assertEq(usdc.balanceOf(carol) - otherBefore, r[8]);
            assertEq(payerBefore - usdc.balanceOf(bob), r[4] + r[6] + r[7] + r[8]);
            for (uint256 j; j < 5; ++j) {
                IPaymentAgreementFinalizer.PaymentEscrow memory escrow = finalizer.getEscrow(ids[j]);
                assertEq(uint256(escrow.status), r[9 + j]);
                assertEq(escrow.feeBps, fees[j]);
                assertEq(escrow.platformPayable, platforms[j]);
            }
        }
    }
}
