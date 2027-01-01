// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

// Only the testLean methods run. Reuse the repository fixtures, test keys and
// mock tokens. The registry, managers, storage libraries and printers are real.
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {RoundManager, RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {ILedgerEntryToken} from "../src/interfaces/ILedgerEntryToken.sol";
import {ISecondaryTradeStorage} from "../src/interfaces/ISecondaryTradeStorage.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {Token} from "../src/storage/LexScrowStorage.sol";
import {Offer, OfferStatus, PostOfferParams, SecondaryEscrowStatus} from "../src/storage/SecondaryTradeStorage.sol";
import {DealManagerSecondaryTradeTest} from "../test/DealManagerSecondaryTradeTest.t.sol";
import {CyberCorpHelper, MockPaymentToken} from "../test/RoundManagerTest.t.sol";
import {Test} from "forge-std/Test.sol";

contract CompareTrade is DealManagerSecondaryTradeTest {
    function attemptQuote(bool sell, bytes32 id, uint256 k) external {
        require(msg.sender == address(this));
        if (sell) _acceptSellOfferPartial(id, k);
        else _acceptBuyOfferPartial(id, k);
    }

    function testLeanQuote() public {
        uint256[10][] memory rows = abi.decode(vm.readFileBinary("test/res/quote.bin"), (uint256[10][]));
        uint256 initial = vm.snapshotState();
        for (uint256 i; i < rows.length; ++i) {
            assertTrue(vm.revertToState(initial));
            uint256[10] memory r = rows[i];
            bool sell = r[0] == 1;
            PostOfferParams memory p = sell ? _defaultSellOfferParams() : _defaultBuyOfferParams();
            p.units = 3;
            p.consideration = r[1];
            vm.prank(sell ? seller : buyer);
            bytes32 id = dm.postOffer(_signedOffer(p));
            if (r[2] == 1) {
                this.attemptQuote(sell, id, 1);
                this.attemptQuote(sell, id, 1);
                _voidSettlementBothParties(dm.getOffer(id).settlementAgreementIds[0]);
            }
            vm.prank(owner);
            dm.setMinTradeThreshold(r[4], r[5]);
            Offer memory prior = dm.getOffer(id);
            assertEq(prior.unitsAccepted, r[6]);
            assertEq(prior.paymentAccepted, r[7]);

            (bool ok, bytes memory err) = address(this).call(abi.encodeCall(this.attemptQuote, (sell, id, r[3])));
            assertEq(ok, r[8] == 0, vm.toString(i));
            if (r[8] == 1) {
                assertEq(err, abi.encodeWithSelector(ISecondaryTradeStorage.BelowMinTradeThreshold.selector));
            }
            if (r[8] == 2) assertEq(err, abi.encodeWithSelector(ISecondaryTradeStorage.UnitsExceedOffer.selector));
            if (r[8] == 3) assertEq(err, abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
            if (r[8] == 4) {
                assertEq(err, abi.encodeWithSelector(ISecondaryTradeStorage.ZeroConsiderationFill.selector));
            }
            Offer memory afterQuote = dm.getOffer(id);
            assertEq(afterQuote.unitsAccepted, r[6] + (ok ? r[3] : 0));
            assertEq(afterQuote.paymentAccepted, r[7] + r[9]);
            assertEq(afterQuote.settlementAgreementIds.length, prior.settlementAgreementIds.length + (ok ? 1 : 0));
        }
    }

    function testLeanTrade() public {
        uint256[11][] memory rows = abi.decode(vm.readFileBinary("test/res/trade.bin"), (uint256[11][]));
        uint256 initial = vm.snapshotState();
        uint256 beforeSeller = paymentToken.balanceOf(seller);
        uint256 beforeBuyer = paymentToken.balanceOf(buyer);
        bytes32 id;
        for (uint256 i; i < rows.length; ++i) {
            uint256[11] memory r = rows[i];
            bool sell = r[0] == 1;
            if (r[1] == 0) {
                assertTrue(vm.revertToState(initial));
                PostOfferParams memory p = sell ? _defaultSellOfferParams() : _defaultBuyOfferParams();
                p.units = 3;
                p.consideration = 5;
                vm.prank(sell ? seller : buyer);
                id = dm.postOffer(_signedOffer(p));
            } else if (r[1] == 1) {
                if (sell) _acceptSellOfferPartial(id, r[2]);
                else _acceptBuyOfferPartial(id, r[2]);
            } else if (r[1] == 2) {
                _voidSettlementBothParties(dm.getOffer(id).settlementAgreementIds[r[2]]);
            } else if (r[1] == 3) {
                dm.finalizeSecondaryTradeAgreement(dm.getOffer(id).settlementAgreementIds[r[2]]);
            } else {
                assertEq(r[1], 4);
                vm.prank(sell ? seller : buyer);
                dm.cancelOffer(id);
            }
            Offer memory o = dm.getOffer(id);
            assertEq(o.unitsAccepted, r[3]);
            assertEq(o.paymentAccepted, r[4]);
            assertEq(o.unitsFinalized, r[5]);
            assertEq(_consumed(sellerTokenId), r[5]);
            assertEq(paymentToken.balanceOf(seller) - beforeSeller, r[6]);
            assertEq(certPrinter.unitsReserved(sellerTokenId), r[7]);
            assertEq(paymentToken.balanceOf(address(dm)), r[8]);
            assertEq(beforeBuyer - paymentToken.balanceOf(buyer), r[6] + r[8]);
            assertEq(o.status == OfferStatus.CANCELLED, r[9] == 1);
            uint256 pending;
            for (uint256 j; j < o.settlementAgreementIds.length; ++j) {
                if (dm.getSecondaryEscrow(o.settlementAgreementIds[j]).status == SecondaryEscrowStatus.ACCEPTED) {
                    ++pending;
                }
            }
            assertEq(pending, r[10]);
        }
    }
}

contract CompareRound is Test {
    uint256 private constant OFFICER = 0xCAD;
    uint256 private constant INVESTOR = 0xA11CE;
    CyberAgreementRegistry private registry;
    RoundManager private rm;
    MockPaymentToken private payment;
    address private corp;

    function setUp() public {
        payment = new MockPaymentToken();
        CyberCorpFactory factory;
        address rmFactory;
        (registry, factory,,,, rmFactory,,) = CyberCorpHelper.deployRegistryAndFactories(address(this));
        CyberCorpHelper.createTemplate(registry);
        RoundManagerFactory(rmFactory).setPlatformPayable(address(this));
        RoundManagerFactory(rmFactory).setDefaultFeeRatio(25);
        address manager;
        (corp,,,, manager) = CyberCorpHelper.deployCorp(factory, "Test Corp", vm.addr(OFFICER), vm.addr(OFFICER));
        rm = RoundManager(manager);
        address investor = vm.addr(INVESTOR);
        payment.transfer(investor, 100_000e6);
        vm.prank(investor);
        payment.approve(manager, type(uint256).max);
    }

    function testLeanMinimum() public {
        uint256[7][] memory rows = abi.decode(vm.readFileBinary("test/res/minimum.bin"), (uint256[7][]));
        uint256 initial = vm.snapshotState();
        address officer = vm.addr(OFFICER);
        address investor = vm.addr(INVESTOR);
        for (uint256 i; i < rows.length; ++i) {
            assertTrue(vm.revertToState(initial));
            uint256[7] memory r = rows[i];
            uint256 beforePayment = payment.balanceOf(investor);
            vm.startPrank(officer);
            bytes32 id = CyberCorpHelper.createRound(
                rm,
                address(payment),
                CyberCorpHelper.TEMPLATE_ID,
                1_000_000e6,
                1,
                100_000e6,
                r[0],
                10_000_000e18,
                RoundType.FounderApproved,
                OFFICER,
                corp,
                false
            );
            rm.setRoundMinimum(id, 100, block.timestamp + 30 days);
            vm.stopPrank();
            vm.startPrank(investor);
            (bytes32 agreement,) = CyberCorpHelper.submitEOI(rm, registry, id, 1, 1, 100, officer, INVESTOR);
            vm.stopPrank();
            uint256 expiry = rm.getEscrowDetails(agreement).expiry;
            assertEq(expiry, block.timestamp + 7 days);
            bytes32[] memory ids = new bytes32[](1);
            ids[0] = agreement;
            uint256[] memory amounts = new uint256[](1);
            vm.startPrank(officer);
            amounts[0] = 99;
            rm.setCommitments(ids, amounts);
            vm.expectRevert(RoundManager.MinimumNotMet.selector);
            rm.markMinimumMet(id, ids);
            amounts[0] = 101;
            rm.setCommitments(ids, amounts);
            assertEq(rm.getCommittedAmount(agreement), 100);
            rm.markMinimumMet(id, ids);
            vm.expectRevert(RoundManager.MinimumAlreadyMet.selector);
            rm.markMinimumMet(id, ids);
            amounts[0] = 0;
            vm.expectRevert(RoundManager.MinimumAlreadyMet.selector);
            rm.setCommitments(ids, amounts);
            vm.stopPrank();
            vm.warp(expiry - 7 days + r[1]);
            if (r[3] == 1) vm.expectRevert(RoundManager.EOIExpired.selector);
            if (r[3] == 2) vm.expectRevert(RoundManager.EOINotExpired.selector);
            if (r[3] == 3) vm.expectRevert(abi.encodeWithSelector(RoundManager.CommitmentLocked.selector, agreement));
            if (r[2] == 0) {
                rm.settle(ids);
            } else if (r[2] == 1) {
                vm.prank(officer);
                rm.reject(agreement, false);
            } else {
                vm.prank(investor);
                rm.recallEOI(agreement, false);
            }
            (uint256 minimum,, bool met, uint256 raised, uint256 committed) = rm.getRoundMinimum(id);
            assertEq(minimum, 100);
            assertTrue(met);
            assertEq(raised, r[4]);
            assertEq(committed, r[5]);
            assertEq(rm.getCommittedAmount(agreement), r[5]);
            assertEq(payment.balanceOf(address(rm)), r[5]);
            assertEq(payment.balanceOf(investor), beforePayment - 100 + r[6]);
            assertEq(raised + committed + r[6], 100);
        }
    }

    function testLeanRound() public {
        uint256[6][] memory rows = abi.decode(vm.readFileBinary("test/res/round.bin"), (uint256[6][]));
        uint256 initial = vm.snapshotState();
        address officer = vm.addr(OFFICER);
        address investor = vm.addr(INVESTOR);
        for (uint256 i; i < rows.length; ++i) {
            assertTrue(vm.revertToState(initial));
            uint256[6] memory r = rows[i];
            vm.startPrank(officer);
            bytes32 id = CyberCorpHelper.createRound(
                rm,
                address(payment),
                CyberCorpHelper.TEMPLATE_ID,
                1_000_000e6,
                r[1],
                100_000e6,
                r[0],
                10_000_000e18,
                RoundType.FounderApproved,
                OFFICER,
                corp,
                false
            );
            vm.stopPrank();
            uint256 beforePayment = payment.balanceOf(investor);
            vm.startPrank(investor);
            (bytes32 agreement,) = CyberCorpHelper.submitEOI(rm, registry, id, 1, r[1], r[2], officer, INVESTOR);
            vm.stopPrank();
            uint256 afterPayment = payment.balanceOf(investor);
            assertEq(beforePayment - afterPayment, r[2]);
            vm.prank(officer);
            rm.allocate(agreement, r[1]);
            assertEq(rm.getRound(id).raised, r[3]);
            assertEq(beforePayment - payment.balanceOf(investor), r[3]);
            assertEq(payment.balanceOf(investor) - afterPayment, r[4]);
            assertEq(payment.balanceOf(address(rm)), 0);
            Token memory cert = rm.getEscrowDetails(agreement).corpAssets[0];
            assertEq(ILedgerEntryToken(cert.tokenAddress).getCertificateDetails(cert.tokenId).unitsRepresented, r[5]);
        }
    }
}
