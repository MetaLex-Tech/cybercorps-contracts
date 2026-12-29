// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {DeploymentConstants} from "../script/libs/DeploymentConstants.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {SecurityClass, SecuritySeries} from "../src/CyberCorpConstants.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberCorpSingleFactory} from "../src/CyberCorpSingleFactory.sol";
import {DealManager} from "../src/DealManager.sol";
import {DealManagerFactory} from "../src/DealManagerFactory.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {IssuanceManagerFactory} from "../src/IssuanceManagerFactory.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {LeXcheXMinter} from "../src/creds/lexchexMinter.sol";
import {ICyberAgreementRegistry} from "../src/interfaces/ICyberAgreementRegistry.sol";
import {CertificateDetails, ILedgerEntryToken} from "../src/interfaces/ILedgerEntryToken.sol";
import {ILexChex} from "../src/interfaces/ILexChex.sol";
import {CyberCertData} from "../src/interfaces/IRoundManager.sol";
import {Round, RoundType} from "../src/libs/RoundLib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {EscrowStatus} from "../src/storage/LexScrowStorage.sol";
import {
    AcceptOfferParams,
    ExemptionPathway,
    HostingMode,
    OfferSide,
    PostOfferParams,
    SecondaryEscrowStatus
} from "../src/storage/SecondaryTradeStorage.sol";
import {CyberCorpHelper, MockPaymentToken} from "./RoundManagerTest.t.sol";
import {CyberAgreementUtils} from "./libs/CyberAgreementUtils.sol";
import {LeXcheXUtils} from "./libs/LeXcheXUtils.sol";
import {MigratedAccountLib} from "./libs/MigratedAccount.sol";
import {OfferorAgreementSigner} from "./libs/OfferorAgreementSigner.sol";
import {SafeRoundFixture} from "./libs/SafeRoundFixture.sol";
import {AgreementDigestLib, SafeTestLib} from "./libs/SafeTestLib.sol";
import {ECDSA} from "openzeppelin-contracts/utils/cryptography/ECDSA.sol";

/// @notice A Safe officer on Base while the registry and the company upgrade at different times. Uses the live
/// registry, factories, companies and Safe contracts after the December 2026 release.
///
/// | Registry | RoundManager       | Create a Safe-signed round | Investor signs                       |
/// |----------|--------------------|----------------------------|--------------------------------------|
/// | live     | live 5.2           | refused                    | -                                    |
/// | live     | 5.3                | created                    | refused by the registry              |
/// | new      | live 5.2           | refused                    | -                                    |
/// | new      | 5.3                | created                    | complete                             |
/// | new      | live 4, then 5.3   | created after the upgrade  | complete                             |
///
/// So the registry must upgrade before any RoundManager. An ordinary officer wallet works in each row.
/// Requires `RPC_URL_BASE`.
contract SafeSignatureUpgradeForkTest is SafeRoundFixture {
    uint256 private constant FORK_BLOCK = 74_650_000;
    /// @dev A live v4 company, also used by Issue218MixedVersionEscrowForkTest.
    address private constant LIVE_V4_CORP = 0x3C60411a819597A10893C85FeC6262843e4dE990;

    DeploymentConstants.CoreDeployment private core;

    function setUp() public {
        string memory rpc = vm.envOr("RPC_URL_BASE", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc, FORK_BLOCK);
        start = vm.getBlockTimestamp();
        core = DeploymentConstants.coreV2(DeploymentConstants.BASE);
        registry = CyberAgreementRegistry(core.cyberAgreementRegistry);

        _createSafeOwners();
        // The live Safe factory, singleton and fallback handler on Base.
        officerSafe = SafeTestLib.deploy(owners, 2, 0x5afe);
        (investor, investorKey) = makeAddrAndKey("safe-upgrade-investor");
        paymentToken = new MockPaymentToken();
        paymentToken.transfer(investor, MAX_TICKET);

        vm.prank(core.metalexSafe);
        CyberCorpHelper.createTemplate(registry);
        address rm;
        (corp,,,, rm) = CyberCorpHelper.deployCorp(
            CyberCorpFactory(core.cyberCorpFactory), "Safe Upgrade Corp", officerSafe, officerSafe
        );
        roundManager = RoundManager(rm);
        assertEq(roundManager.DEPLOY_VERSION(), "5.2", "the company starts on the live release");
        vm.prank(investor);
        paymentToken.approve(rm, type(uint256).max);
    }

    function test_LiveRegistry_LiveRoundManager_RefusesTheSafe() public {
        _expectRoundRefused();
    }

    function test_NewRegistry_LiveRoundManager_RefusesTheSafe() public {
        _upgradeRegistry();
        _expectRoundRefused();
    }

    /// @dev The wrong order: the round exists, but no investor can sign until the registry upgrades.
    function test_LiveRegistry_NewRoundManager_StopsAtTheRegistry() public {
        _upgradeRoundManager();
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        vm.expectRevert();
        roundManager.allocate(agreementId, MAX_TICKET);

        _upgradeRegistry();
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    function test_NewRegistry_NewRoundManager_Completes() public {
        _upgradeRegistry();
        _upgradeRoundManager();
        bytes32 roundId = _createRound(RoundType.FCFS);
        _assertComplete(roundId, _submitAsInvestor(roundId), investor);
    }

    function test_LiveV4Company_CompletesAfterItsUpgrade() public {
        corp = LIVE_V4_CORP;
        roundManager = RoundManager(CyberCorp(corp).roundManager());
        assertEq(roundManager.DEPLOY_VERSION(), "4");
        (address founder,,,) = CyberCorp(corp).companyOfficers(0);
        BorgAuth auth = CyberCorp(corp).AUTH();
        vm.startPrank(founder);
        auth.updateRole(officerSafe, 200);
        vm.stopPrank();
        vm.prank(investor);
        paymentToken.approve(address(roundManager), type(uint256).max);

        _upgradeRegistry();
        _upgradeWholeCompany();
        bytes32 roundId = _createRound(RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
    }

    /// @notice An ordinary officer wallet has the same result before and after the registry upgrade, with the
    /// company still on the live release.
    function test_OrdinaryOfficer_LiveCompany_WorksBeforeAndAfterTheRegistryUpgrade() public {
        uint256 officerKey = _deployOrdinaryCompany();
        uint256 snapshot = vm.snapshotState();
        _ordinaryRound(officerKey);
        vm.revertToState(snapshot);
        _upgradeRegistry();
        _ordinaryRound(officerKey);
        vm.revertToState(snapshot);
        _upgradeRegistry();
        _upgradeRoundManager();
        _ordinaryRound(officerKey);
    }

    function test_PaidRound_SettlesAfterRegistryOnlyUpgrade() public {
        bytes32 roundId = _createOrdinaryRound(_deployOrdinaryCompany(), RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        assertTrue(registry.hasSigned(agreementId, investor));
        assertFalse(registry.isFinalized(agreementId));
        assertEq(uint256(roundManager.getEscrowDetails(agreementId).status), uint256(EscrowStatus.PAID));
        assertEq(paymentToken.balanceOf(address(roundManager)), MAX_TICKET);

        _upgradeRegistry();

        assertEq(roundManager.DEPLOY_VERSION(), "5.2");
        assertTrue(CyberCorp(corp).isCyberCORPOfficer(officerSafe));
        _allocateAndCheckPayment(roundId, agreementId);
    }

    function test_ExtendedPaidRound_SettlesAfterCompanyUpgrade() public {
        bytes32 roundId = _createOrdinaryRound(_deployOrdinaryCompany(), RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);
        uint256 extendedEnd = start + DURATION + 1 days;
        vm.prank(officerSafe);
        roundManager.setRoundEndTime(roundId, extendedEnd);

        _upgradeRegistry();
        _upgradeRoundManager();

        assertEq(roundManager.getRound(roundId).endTime, extendedEnd);
        _allocateAndCheckPayment(roundId, agreementId);
    }

    function test_ExistingEIP7702Officer_SettlesWithOriginalSignatureAfterRegistryUpgrade() public {
        uint256 officerKey = _deployOrdinaryCompany();
        MigratedAccountLib.delegate7702(vm, officerSafe, makeAddr("officer-delegate"));
        bytes32 roundId = _createOrdinaryRound(officerKey, RoundType.FounderApproved);
        bytes32 agreementId = _submitAsInvestor(roundId);

        _upgradeRegistry();

        assertEq(roundManager.DEPLOY_VERSION(), "5.2");
        _allocateAndCheckPayment(roundId, agreementId);
    }

    function test_PartiallyFilledFCFSRound_AcceptsAnotherInvestorAfterRegistryUpgrade() public {
        bytes32 roundId = _createOrdinaryRound(_deployOrdinaryCompany(), RoundType.FCFS);
        bytes32 firstId = _submitAsInvestor(roundId);
        address firstInvestor = investor;
        _assertComplete(roundId, firstId, firstInvestor);
        assertEq(roundManager.getRound(roundId).raised, MAX_TICKET);
        _fundSecondInvestor();

        _upgradeRegistry();

        assertEq(roundManager.DEPLOY_VERSION(), "5.2");
        _assertComplete(roundId, firstId, firstInvestor);
        _assertComplete(roundId, _submitAsInvestor(roundId), investor);
        assertEq(roundManager.getRound(roundId).raised, 2 * MAX_TICKET);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
    }

    function test_ExistingMinimumCommitment_SettlesOnLiveManagerAfterRegistryUpgrade() public {
        _settleExistingMinimum(false);
    }

    function test_ExistingMinimumCommitment_SettlesOnNewManagerAfterRegistryUpgrade() public {
        _settleExistingMinimum(true);
    }

    function test_ExistingUnmetMinimum_RefundsAfterUpgrades() public {
        (bytes32 roundId, bytes32 agreementId) = _commitBeforeUpgrade();

        _upgradeRegistry();
        _upgradeRoundManager();

        vm.warp(start + DURATION + 1);
        vm.prank(investor);
        roundManager.recallEOI(agreementId);
        assertEq(paymentToken.balanceOf(investor), MAX_TICKET);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
        assertEq(roundManager.getCommittedAmount(agreementId), 0);
        assertEq(roundManager.getRound(roundId).raised, 0);
        assertEq(uint256(roundManager.getEscrowDetails(agreementId).status), uint256(EscrowStatus.VOIDED));
        assertFalse(registry.isFinalized(agreementId));
    }

    function test_PendingAgreement_UsesExistingDelegationAndSignaturesAfterRegistryUpgrade() public {
        (address officer, uint256 officerKey) = makeAddrAndKey("agreement-officer");
        bytes32 id = _createPendingAgreement(officer);
        vm.prank(investor);
        registry.setDelegation(officer, start + 1 days);
        bytes memory officerSignature = _signAgreement(id, officer, officerKey);
        vm.prank(officer);
        registry.signContract(id, new string[](2), officerSignature, false, "");
        bytes memory delegatedSignature = _signAgreement(id, investor, officerKey);
        uint256 signedAt = registry.getSignatureTimestamp(id, officer);
        assertGt(signedAt, 0);

        _upgradeRegistry();

        assertEq(registry.getSignatureTimestamp(id, officer), signedAt);
        assertFalse(registry.hasSigned(id, investor));
        uint256 snapshot = vm.snapshotState();
        vm.warp(start + 1 days);
        vm.prank(officer);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        registry.signContractFor(investor, id, new string[](2), delegatedSignature, false, "");
        vm.revertToState(snapshot);

        vm.startPrank(officer);
        registry.signContractFor(investor, id, new string[](2), delegatedSignature, false, "");
        registry.finalizeContract(id);
        vm.stopPrank();
        assertTrue(registry.hasSigned(id, investor));
        assertTrue(registry.isFinalized(id));
    }

    function test_PendingVoid_UsesExistingSignaturesAfterRegistryUpgrade() public {
        (address officer, uint256 officerKey) = makeAddrAndKey("agreement-officer");
        bytes32 id = _createPendingAgreement(officer);
        bytes32 domain = registry.DOMAIN_SEPARATOR();
        bytes32 typeHash = registry.VOIDSIGNATUREDATA_TYPEHASH();
        bytes memory investorSignature =
            CyberAgreementUtils.signVoidAgreementTypedData(vm, domain, typeHash, id, investor, investorKey);
        bytes memory officerSignature =
            CyberAgreementUtils.signVoidAgreementTypedData(vm, domain, typeHash, id, officer, officerKey);
        vm.prank(investor);
        registry.voidContractFor(id, investor, investorSignature);
        assertFalse(registry.isVoided(id));

        _upgradeRegistry();

        registry.voidContractFor(id, officer, officerSignature);
        assertTrue(registry.isVoided(id));
        assertFalse(registry.isFinalized(id));
    }

    function test_PendingTicket_CompletesWithLiveDealManagerAfterRegistryUpgrade() public {
        uint256 officerKey = _deployOrdinaryCompany();
        DealManager dealManager = DealManager(CyberCorp(corp).dealManager());
        assertEq(dealManager.DEPLOY_VERSION(), "5.1");
        address printer = _createPrinter();
        address[] memory printers = new address[](1);
        printers[0] = printer;
        address[] memory parties = new address[](2);
        parties[0] = officerSafe;
        parties[1] = investor;
        string[][] memory values = new string[][](2);
        values[0] = new string[](2);
        values[1] = new string[](2);
        CertificateDetails[] memory certs = new CertificateDetails[](1);
        certs[0] = _certificate();
        bytes32 id = keccak256(
            abi.encode(CyberCorpHelper.TEMPLATE_ID, SALT, new string[](1), parties, bytes32(0), address(dealManager))
        );
        bytes memory officerSignature = _signAgreement(id, officerSafe, officerKey);
        bytes memory investorSignature = _signAgreement(id, investor, investorKey);
        vm.prank(officerSafe);
        dealManager.proposeAndSignDeal(
            printers,
            address(paymentToken),
            MAX_TICKET,
            CyberCorpHelper.TEMPLATE_ID,
            SALT,
            new string[](1),
            parties,
            certs,
            officerSafe,
            officerSignature,
            values,
            new address[](0),
            bytes32(0),
            start + DURATION
        );
        assertTrue(registry.hasSigned(id, officerSafe));
        assertFalse(registry.isFinalized(id));

        _upgradeRegistry();

        uint256 proceeds = MAX_TICKET - dealManager.computeFee(MAX_TICKET);
        vm.startPrank(investor);
        paymentToken.approve(address(dealManager), MAX_TICKET);
        dealManager.signAndFinalizeDeal(investor, id, values[1], investorSignature, false, "Investor", "");
        vm.stopPrank();
        assertTrue(registry.isFinalized(id));
        assertEq(uint256(dealManager.getEscrowDetails(id).status), uint256(EscrowStatus.FINALIZED));
        assertEq(ILedgerEntryToken(printer).balanceOf(investor), 1);
        assertEq(paymentToken.balanceOf(investor), 0);
        assertEq(paymentToken.balanceOf(CyberCorp(corp).companyPayable()), proceeds);
        assertEq(paymentToken.balanceOf(address(dealManager)), 0);
    }

    function test_ExistingSecondaryOffer_SettlesOnLiveManagerAfterRegistryUpgrade() public {
        _settleExistingOffer(false);
    }

    function test_ExistingSecondaryOffer_SettlesOnNewManagerAfterRegistryUpgrade() public {
        _settleExistingOffer(true);
    }

    function test_ExistingSecondaryOffer_CancelsAfterUpgrades() public {
        (DealManager manager, ILedgerEntryToken printer, uint256 tokenId, bytes32 offerId) = _postOffer();
        assertEq(printer.unitsReserved(tokenId), 100);

        _upgradeRegistry();
        _upgradeDealManager(manager, officerSafe);

        vm.prank(officerSafe);
        manager.cancelOffer(offerId);
        assertEq(printer.legalOwnerOf(tokenId), officerSafe);
        assertEq(printer.unitsReserved(tokenId), 0);
        assertEq(paymentToken.balanceOf(address(manager)), 0);
    }

    /// @notice Apps find out if a registry accepts contract signatures with a read-only call that carries a
    /// malformed signature. The live build fails in OpenZeppelin's ECDSA. The new build gives its own error.
    function test_CapabilityRead_TellsTheBuildsApart() public {
        _expectProbe(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 1));
        _upgradeRegistry();
        _expectProbe(abi.encodeWithSelector(CyberAgreementRegistry.SignatureVerificationFailed.selector));
    }

    /// @notice The live LeXcheXMinter keeps its settings. The new mapping takes the first free slot of its gap.
    function test_LiveMinter_KeepsItsSettingsAfterTheUpgrade() public {
        LeXcheXMinter minter = LeXcheXMinter(core.lexchexMinter);
        bytes memory before = _minterSettings(minter);
        address next = address(new LeXcheXMinter());
        vm.prank(core.metalexSafe);
        minter.upgradeToAndCall(next, "");
        assertEq(_minterSettings(minter), before);
        assertFalse(minter.usedRenewalAuthorizations(keccak256("unused")));
    }

    function test_PreUpgradeCredential_RemainsValidAndRenewsWithNewAuthorization() public {
        LeXcheXMinter minter = LeXcheXMinter(core.lexchexMinter);
        ILexChex credential = ILexChex(minter.lexchex());
        LeXcheXMinter.MintRequest memory request;
        request.uuid = SALT;
        request.owner = investor;
        request.investorName = "Existing Investor";
        request.investorType = "Entity";
        request.investorJurisdiction = "US";
        request.investorContact = "investor@example.com";
        request.expiry = start + DURATION;
        vm.prank(core.metalexSafe);
        uint256 tokenId = minter.adminMintFor(request);
        assertTrue(credential.hasValidLexCheX(investor));
        bytes32 previousAccreditation = keccak256(abi.encode(credential.accreditations(tokenId)));

        address next = address(new LeXcheXMinter());
        vm.prank(core.metalexSafe);
        minter.upgradeToAndCall(next, "");

        assertTrue(credential.hasValidLexCheX(investor));
        assertEq(keccak256(abi.encode(credential.accreditations(tokenId))), previousAccreditation);
        (address authority, uint256 key) = makeAddrAndKey("renewal-authority");
        BorgAuth auth = BorgAuth(minter.auth());
        uint256 adminRole = auth.ADMIN_ROLE();
        vm.prank(core.metalexSafe);
        auth.updateRole(authority, adminRole);
        request.expiry += DURATION;
        uint256 deadline = start + 1 days;
        bytes memory authorization = LeXcheXUtils.signRenewalAuthorizationTypedData(
            vm,
            minter.DOMAIN_SEPARATOR(),
            minter.RENEWAL_AUTHORITY_TYPEHASH(),
            LeXcheXMinter.AuthorityData(
                request.uuid,
                request.owner,
                request.investorName,
                request.investorType,
                request.investorJurisdiction,
                request.investorContact,
                request.mintPrice,
                request.expiry,
                request.paymentToken
            ),
            key,
            tokenId,
            deadline
        );
        vm.prank(investor);
        minter.requestRenewal(request, tokenId, deadline, authority, authorization);
        assertEq(credential.accreditations(tokenId).expiryDate, request.expiry);
        assertEq(credential.balanceOf(investor), 1);
        assertTrue(credential.hasValidLexCheX(investor));
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    function _minterSettings(LeXcheXMinter minter) private view returns (bytes memory) {
        return abi.encode(
            minter.lexchex(),
            minter.dealRegistry(),
            minter.treasury(),
            minter.auth(),
            address(minter.AUTH()),
            minter.DOMAIN_SEPARATOR(),
            minter.AUTHORITY_TYPEHASH(),
            minter.name(),
            minter.version()
        );
    }

    function _expectProbe(bytes memory reason) private {
        ICyberAgreementRegistry.Template memory template;
        template.title = "probe";
        template.legalContractUri = "probe";
        address[] memory parties = new address[](1);
        parties[0] = address(0xdEaD);
        string[][] memory partyValues = new string[][](1);
        vm.expectRevert(reason);
        registry.createBoundContractAndSignFor(
            template, 0, new string[](0), parties, partyValues, type(uint256).max, hex"00"
        );
    }

    function _signAgreement(bytes32 id, address party, uint256 key) private view returns (bytes memory) {
        (string memory uri,, string[] memory globalFields, string[] memory partyFields) =
            registry.getTemplateDetails(CyberCorpHelper.TEMPLATE_ID);
        bytes32 digest = AgreementDigestLib.digest(
            registry, id, party, uri, globalFields, partyFields, new string[](1), new string[](2)
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _createPendingAgreement(address officer) private returns (bytes32) {
        address[] memory parties = new address[](2);
        parties[0] = officer;
        parties[1] = investor;
        string[][] memory values = new string[][](2);
        values[0] = new string[](2);
        values[1] = new string[](2);
        vm.prank(officer);
        return registry.createContract(
            CyberCorpHelper.TEMPLATE_ID, SALT, new string[](1), parties, values, bytes32(0), officer, start + DURATION
        );
    }

    function _createPrinter() private returns (address) {
        IssuanceManager issuance = IssuanceManager(CyberCorp(corp).issuanceManager());
        vm.prank(officerSafe);
        return issuance.createCertPrinter(
            new string[](0),
            "Common Stock",
            "CS",
            "ipfs://terms",
            SecurityClass.CommonStock,
            SecuritySeries.SeriesA,
            address(0),
            ""
        );
    }

    function _certificate() private pure returns (CertificateDetails memory) {
        return CertificateDetails({
            signingOfficerName: "Officer",
            signingOfficerTitle: "CEO",
            investmentAmountUSD: MAX_TICKET,
            issuerUSDValuationAtTimeOfInvestment: VALUATION,
            unitsRepresented: 100,
            legalDetails: "",
            extensionData: ""
        });
    }

    function _postOffer()
        private
        returns (DealManager manager, ILedgerEntryToken printer, uint256 tokenId, bytes32 offerId)
    {
        uint256 officerKey = _deployOrdinaryCompany();
        manager = DealManager(CyberCorp(corp).dealManager());
        assertEq(manager.DEPLOY_VERSION(), "5.1");
        printer = ILedgerEntryToken(_createPrinter());
        vm.startPrank(officerSafe);
        manager.setPathwayThresholdConditions(ExemptionPathway.SECTION_4A7, new address[](0), true);
        tokenId = IssuanceManager(CyberCorp(corp).issuanceManager())
            .createCertAndAssign(address(printer), officerSafe, _certificate());
        printer.setGlobalLegalTransferable(true);
        PostOfferParams memory offer;
        offer.side = OfferSide.SELL;
        offer.certPrinter = address(printer);
        offer.tokenId = tokenId;
        offer.units = 100;
        offer.paymentToken = address(paymentToken);
        offer.consideration = MAX_TICKET;
        offer.validUntil = start + DURATION;
        offer.templateId = CyberCorpHelper.TEMPLATE_ID;
        offer.salt = SALT;
        offer.globalValues = new string[](1);
        offer.offerorPartyValues = new string[](2);
        offer.openEndorsementSig = "endorsement";
        offer.offerorAgreementSig = OfferorAgreementSigner.sign(vm, address(manager), officerSafe, officerKey, offer);
        offerId = manager.postOffer(offer);
        vm.stopPrank();
    }

    function _settleExistingOffer(bool upgradeManager) private {
        (DealManager manager, ILedgerEntryToken printer, uint256 tokenId, bytes32 offerId) = _postOffer();
        assertEq(printer.unitsReserved(tokenId), 100);
        address[] memory parties = new address[](2);
        parties[0] = officerSafe;
        parties[1] = investor;
        uint256 salt = uint256(keccak256(abi.encodePacked(SALT, uint256(0))));
        bytes32 id = keccak256(
            abi.encode(CyberCorpHelper.TEMPLATE_ID, salt, new string[](1), parties, bytes32(0), address(manager))
        );
        AcceptOfferParams memory acceptance;
        acceptance.offerId = offerId;
        acceptance.units = 100;
        acceptance.exemptionPathway = ExemptionPathway.SECTION_4A7;
        acceptance.buyerName = "Buyer";
        acceptance.buyerHostingMode = HostingMode.DIRECT;
        acceptance.acceptorPartyValues = new string[](2);
        acceptance.acceptorAgreementSig = _signAgreement(id, investor, investorKey);

        _upgradeRegistry();
        if (upgradeManager) _upgradeDealManager(manager, officerSafe);

        vm.startPrank(investor);
        paymentToken.approve(address(manager), MAX_TICKET);
        assertEq(manager.acceptOffer(acceptance), id);
        vm.stopPrank();
        assertEq(paymentToken.balanceOf(address(manager)), MAX_TICKET);
        manager.finalizeSecondaryTradeAgreement(id);
        assertEq(uint256(manager.getSecondaryEscrow(id).status), uint256(SecondaryEscrowStatus.FINALIZED));
        assertTrue(registry.isFinalized(id));
        assertEq(printer.unitsReserved(tokenId), 0);
        assertEq(printer.balanceOf(investor), 1);
        assertEq(paymentToken.balanceOf(investor), 0);
        assertEq(paymentToken.balanceOf(address(manager)), 0);
        uint256 feeRatio = DealManagerFactory(core.dealManagerFactory).getSecondaryFeeRatio();
        assertEq(paymentToken.balanceOf(officerSafe), MAX_TICKET - (MAX_TICKET * feeRatio / 10_000));
    }

    function _ordinaryRound(uint256 officerKey) private {
        bytes32 roundId = _createOrdinaryRound(officerKey, RoundType.FounderApproved);
        _allocateAndCheckPayment(roundId, _submitAsInvestor(roundId));
    }

    function _deployOrdinaryCompany() private returns (uint256 officerKey) {
        (officerSafe, officerKey) = makeAddrAndKey("safe-upgrade-officer");
        address rm;
        (corp,,,, rm) = CyberCorpHelper.deployCorp(
            CyberCorpFactory(core.cyberCorpFactory), "Ordinary Officer Corp", officerSafe, officerSafe
        );
        roundManager = RoundManager(rm);
        assertEq(roundManager.DEPLOY_VERSION(), "5.2");
        vm.prank(investor);
        paymentToken.approve(rm, type(uint256).max);
    }

    function _createOrdinaryRound(uint256 officerKey, RoundType roundType) private returns (bytes32) {
        (Round memory draft, CyberCertData[] memory certs) = _draft(roundType);
        (draft.escrowedSignature,) = CyberCorpHelper.computeEscrowSignature(
            address(roundManager),
            draft.seriesType,
            RAISE_CAP,
            MIN_TICKET,
            MAX_TICKET,
            roundType,
            start,
            start + DURATION,
            CyberCorpHelper.TEMPLATE_ID,
            address(paymentToken),
            PRICE_PER_UNIT,
            VALUATION,
            officerKey,
            corp
        );
        vm.prank(officerSafe);
        return roundManager.createRound(draft, certs);
    }

    function _allocateAndCheckPayment(bytes32 roundId, bytes32 agreementId) private {
        address payee = CyberCorp(corp).companyPayable();
        uint256 payeeBefore = paymentToken.balanceOf(payee);
        uint256 expectedProceeds = MAX_TICKET - roundManager.computeFee(MAX_TICKET);
        vm.prank(officerSafe);
        roundManager.allocate(agreementId, MAX_TICKET);
        _assertComplete(roundId, agreementId, investor);
        assertEq(roundManager.getRound(roundId).raised, MAX_TICKET);
        assertEq(uint256(roundManager.getEscrowDetails(agreementId).status), uint256(EscrowStatus.FINALIZED));
        assertEq(paymentToken.balanceOf(payee), payeeBefore + expectedProceeds);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
    }

    function _fundSecondInvestor() private {
        (investor, investorKey) = makeAddrAndKey("second-upgrade-investor");
        paymentToken.transfer(investor, MAX_TICKET);
        vm.prank(investor);
        paymentToken.approve(address(roundManager), MAX_TICKET);
    }

    function _commitBeforeUpgrade() private returns (bytes32 roundId, bytes32 agreementId) {
        roundId = _createOrdinaryRound(_deployOrdinaryCompany(), RoundType.FounderApproved);
        vm.prank(officerSafe);
        roundManager.setRoundMinimum(roundId, 2 * MAX_TICKET, start + DURATION + 2 days);
        agreementId = _submitAsInvestor(roundId);
        _commit(agreementId);
    }

    function _commit(bytes32 agreementId) private {
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = agreementId;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = MAX_TICKET;
        vm.prank(officerSafe);
        roundManager.setCommitments(ids, amounts);
    }

    function _settleExistingMinimum(bool upgradeManager) private {
        (bytes32 roundId, bytes32 firstId) = _commitBeforeUpgrade();
        address firstInvestor = investor;
        _fundSecondInvestor();
        bytes32 secondId = _submitAsInvestor(roundId);

        _upgradeRegistry();
        if (upgradeManager) _upgradeRoundManager();

        assertEq(roundManager.getCommittedAmount(firstId), MAX_TICKET);
        _commit(secondId);
        bytes32[] memory ids = new bytes32[](2);
        (ids[0], ids[1]) = firstId < secondId ? (firstId, secondId) : (secondId, firstId);
        vm.prank(officerSafe);
        roundManager.markMinimumMet(roundId, ids);
        roundManager.settle(ids);
        _assertComplete(roundId, firstId, firstInvestor);
        _assertComplete(roundId, secondId, investor);
        assertEq(roundManager.getCommittedAmount(firstId), 0);
        assertEq(roundManager.getCommittedAmount(secondId), 0);
        assertEq(roundManager.getRound(roundId).raised, 2 * MAX_TICKET);
        assertEq(paymentToken.balanceOf(address(roundManager)), 0);
    }

    function _expectRoundRefused() private {
        (Round memory draft, CyberCertData[] memory certs) = _draft(RoundType.FounderApproved);
        draft.escrowedSignature = _roundSignature(RoundType.FounderApproved, RAISE_CAP, _keys(0, 1));
        vm.prank(officerSafe);
        vm.expectRevert();
        roundManager.createRound(draft, certs);
    }

    function _upgradeRegistry() private {
        CyberAgreementUtils.upgradeRegistry(vm, address(registry), core.metalexSafe);
    }

    function _upgradeRoundManager() private {
        address next = address(new RoundManager());
        vm.prank(core.metalexSafe);
        RoundManagerFactory(core.roundManagerFactory).setRefImplementation(next);
        vm.prank(officerSafe);
        roundManager.upgradeToAndCall(next, "");
        assertEq(roundManager.DEPLOY_VERSION(), "5.3");
    }

    function _upgradeDealManager(DealManager manager, address owner) private {
        address next = address(new DealManager());
        vm.prank(core.metalexSafe);
        DealManagerFactory(core.dealManagerFactory).setRefImplementation(next);
        vm.prank(owner);
        manager.upgradeToAndCall(next, "");
        assertEq(manager.DEPLOY_VERSION(), "5.2");
    }

    /// @dev The six calls of `UpgradeV5Script.corpUpgradeCalls`, with the new RoundManager and DealManager.
    function _upgradeWholeCompany() private {
        address corpNext = CyberCorpSingleFactory(core.cyberCorpSingleFactory).getRefImplementation();
        IssuanceManagerFactory issuanceFactory = IssuanceManagerFactory(core.issuanceManagerFactory);
        address dealNext = address(new DealManager());
        vm.prank(core.metalexSafe);
        DealManagerFactory(core.dealManagerFactory).setRefImplementation(dealNext);
        IssuanceManager issuance = IssuanceManager(CyberCorp(corp).issuanceManager());
        DealManager dealManager = DealManager(CyberCorp(corp).dealManager());

        vm.startPrank(officerSafe);
        CyberCorp(corp).upgradeToAndCall(corpNext, "");
        issuance.upgradeToAndCall(issuanceFactory.getRefImplementation(), "");
        dealManager.upgradeToAndCall(dealNext, "");
        vm.stopPrank();
        _upgradeRoundManager();
        vm.startPrank(officerSafe);
        issuance.upgradeCertPrinterBeaconImplementation(issuanceFactory.getCyberCertPrinterRefImplementation());
        issuance.upgradeScripBeaconImplementation(issuanceFactory.getCyberScripRefImplementation());
        vm.stopPrank();
        assertEq(dealManager.DEPLOY_VERSION(), "5.2");
    }
}
