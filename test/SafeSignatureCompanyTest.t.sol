// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Strings} from "openzeppelin-contracts/utils/Strings.sol";
import {CyberAgreementRegistry} from "../src/CyberAgreementRegistry.sol";
import {CyberCorp} from "../src/CyberCorp.sol";
import {CompanyOfficer, SecurityClass, SecuritySeries} from "../src/CyberCorpConstants.sol";
import {CyberCorpFactory} from "../src/CyberCorpFactory.sol";
import {CyberCorpSingleFactory} from "../src/CyberCorpSingleFactory.sol";
import {DealManager} from "../src/DealManager.sol";
import {DealManagerFactory} from "../src/DealManagerFactory.sol";
import {IssuanceManager} from "../src/IssuanceManager.sol";
import {LedgerEntryToken} from "../src/LedgerEntryToken.sol";
import {ParentCoFactory} from "../src/ParentCoFactory.sol";
import {PumpCorpFactory} from "../src/PumpCorpFactory.sol";
import {RoundManager} from "../src/RoundManager.sol";
import {RoundManagerFactory} from "../src/RoundManagerFactory.sol";
import {CyberCertData, RoundType} from "../src/interfaces/IRoundManager.sol";
import {CorpFactoryMetadataLib} from "../src/libs/CorpFactoryMetadataLib.sol";
import {EIP712Lib} from "../src/libs/EIP712Lib.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {CertificateDetails} from "../src/storage/LedgerEntryTokenStorage.sol";
import {CyberCorpHelper} from "./RoundManagerTest.t.sol";
import {AgreementDigestLib, SafeTestLib} from "./libs/SafeTestLib.sol";
import {MockERC20} from "./mock/MockERC20.sol";

/// @notice Company creation and tickets signed by real 2-of-3 Safes.
///
/// | Case                                                              | Result                      |
/// |-------------------------------------------------------------------|-----------------------------|
/// | Company and round, Safe officer, sent by a relayer (both factories) | created                   |
/// | The same with one Safe owner's metadata signature                 | InvalidMetadataSignature    |
/// | The same with one Safe owner's round signature                    | InvalidEscrowedSignature    |
/// | Company and ticket in one Safe transaction                        | created and signed          |
/// | Ticket signed by an officer Safe, accepted by an investor Safe    | the deal completes          |
/// | Ticket that creates its LET contracts, sent by the Safe           | created and signed          |
/// | Ticket proposed or accepted with one signer                       | SignatureVerificationFailed |
/// | ParentCo officer Safe with two signers, one signer                | accepted, refused           |
contract SafeSignatureCompanyTest is Test {
    uint256 private constant SALT = 77;
    uint256 private constant START = 1_700_000_000;
    uint256 private constant END = START + 30 days;
    uint256 private constant SCALE = 10 ** 9;
    uint256 private constant RAISE_CAP = 1_000_000 * SCALE;
    uint256 private constant TICKET = 100_000 * SCALE;
    uint256 private constant PRICE_PER_UNIT = 1 * SCALE;
    uint256 private constant VALUATION = 20_000_000 * SCALE;
    string private constant COMPANY = "Safe Company";

    CyberAgreementRegistry private registry;
    CyberCorpFactory private corpFactory;
    PumpCorpFactory private pumpFactory;
    MockERC20 private paymentToken;

    address private admin = makeAddr("admin");
    address private treasury = makeAddr("treasury");
    address private officerSafe;
    address private investorSafe;
    address[] private owners;
    uint256[] private keys;

    function setUp() public {
        vm.warp(START);
        SafeTestLib.install(vm);
        for (uint256 i = 0; i < 3; i++) {
            (address safeOwner, uint256 key) = makeAddrAndKey(string.concat("safeOwner", vm.toString(i)));
            owners.push(safeOwner);
            keys.push(key);
        }
        officerSafe = SafeTestLib.deploy(owners, 2, 1);
        investorSafe = SafeTestLib.deploy(owners, 2, 2);

        (registry, corpFactory,,,,,,) = CyberCorpHelper.deployRegistryAndFactories(admin);
        BorgAuth auth = corpFactory.AUTH();
        bytes memory init = abi.encodeCall(
            PumpCorpFactory.initialize,
            (
                address(auth),
                address(registry),
                corpFactory.issuanceManagerFactory(),
                corpFactory.cyberCorpSingleFactory(),
                corpFactory.dealManagerFactory(),
                corpFactory.roundManagerFactory(),
                corpFactory.uriBuilder()
            )
        );
        pumpFactory = PumpCorpFactory(address(new ERC1967Proxy(address(new PumpCorpFactory()), init)));
        vm.startPrank(admin);
        CyberCorpHelper.createTemplate(registry);
        pumpFactory.setLexchexAuth(address(auth));
        auth.updateRole(address(pumpFactory), auth.OWNER_ROLE());
        vm.stopPrank();
        paymentToken = new MockERC20("Mock USD", "mUSD", 9);
    }

    /*//////////////////////////////////////////////////////////////
                           company and round
    //////////////////////////////////////////////////////////////*/

    function test_SafeOfficer_CreatesCompanyAndRound() public {
        _assertCompanyAndRound(address(corpFactory));
    }

    function test_SafeOfficer_CreatesCompanyAndRoundThroughPumpCorpFactory() public {
        _assertCompanyAndRound(address(pumpFactory));
    }

    function test_RevertIf_CompanyAndRound_MetadataHasTooFewSigners() public {
        _expectRoundRefused(
            address(corpFactory), _keys(0, 1), _keys(0), CyberCorpFactory.InvalidMetadataSignature.selector
        );
        _expectRoundRefused(
            address(pumpFactory), _keys(0, 1), _keys(0), PumpCorpFactory.InvalidMetadataSignature.selector
        );
    }

    function test_RevertIf_CompanyAndRound_RoundHasTooFewSigners() public {
        _expectRoundRefused(
            address(corpFactory), _keys(0), _keys(0, 1), RoundManager.InvalidEscrowedSignature.selector
        );
    }

    /*//////////////////////////////////////////////////////////////
                                tickets
    //////////////////////////////////////////////////////////////*/

    function test_SafeOfficer_CreatesCompanyAndTicketInOneSafeTransaction() public {
        CompanyOfficer memory officer = _officer();
        bytes32 salt = corpFactory.computeDeploymentSalt(
            keccak256(abi.encodePacked(SALT)), COMPANY, "C-Corp", "DE", "contact", "Arbitration", treasury, officer
        );
        address dealManager =
            DealManagerFactory(corpFactory.dealManagerFactory()).computeDealManagerAddress(salt, address(corpFactory));
        address[] memory parties = _parties();
        bytes32 id = _agreementId(dealManager, parties);
        bytes memory signature = SafeTestLib.sign(vm, officerSafe, _agreementDigest(id, officerSafe, 0), _keys(0, 1));

        SafeTestLib.exec(
            vm,
            officerSafe,
            address(corpFactory),
            abi.encodeCall(
                CyberCorpFactory.deployCyberCorpAndCreateOffer,
                (
                    SALT, COMPANY, "C-Corp", "DE", "contact", "Arbitration", treasury, officer, _certData(),
                    CyberCorpHelper.TEMPLATE_ID, _globalValues(), parties, TICKET, _partyValues(), signature,
                    _certificates(), new address[](0), bytes32(0), START + 7 days
                )
            ),
            _keys(0, 2)
        );
        assertTrue(registry.hasSigned(id, officerSafe));
        assertGt(dealManager.code.length, 0);
    }

    function test_SafeOfficerAndSafeInvestor_CompleteTicket() public {
        (DealManager dealManager, address certPrinter) = _companyWithPrinter();
        address[] memory parties = _parties();
        bytes32 id = _agreementId(address(dealManager), parties);

        bytes memory tooFew = SafeTestLib.sign(vm, officerSafe, _agreementDigest(id, officerSafe, 0), _keys(0));
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        this.propose(dealManager, certPrinter, tooFew);

        this.propose(
            dealManager,
            certPrinter,
            SafeTestLib.sign(vm, officerSafe, _agreementDigest(id, officerSafe, 0), _keys(0, 1))
        );
        assertTrue(registry.hasSigned(id, officerSafe));

        paymentToken.mint(investorSafe, TICKET);
        SafeTestLib.exec(
            vm, investorSafe, address(paymentToken), abi.encodeCall(paymentToken.approve, (address(dealManager), TICKET)), _keys(0, 1)
        );
        string[] memory values = _partyValues()[1];
        tooFew = SafeTestLib.sign(vm, investorSafe, _agreementDigest(id, investorSafe, 1), _keys(2));
        vm.prank(investorSafe);
        vm.expectRevert(CyberAgreementRegistry.SignatureVerificationFailed.selector);
        dealManager.signAndFinalizeDeal(investorSafe, id, values, tooFew, false, "Investor Safe", "");

        bytes memory signature = SafeTestLib.sign(vm, investorSafe, _agreementDigest(id, investorSafe, 1), _keys(1, 2));
        SafeTestLib.exec(
            vm,
            investorSafe,
            address(dealManager),
            abi.encodeCall(
                DealManager.signAndFinalizeDeal, (investorSafe, id, values, signature, false, "Investor Safe", "")
            ),
            _keys(0, 1)
        );
        assertTrue(registry.isFinalized(id));
        assertEq(LedgerEntryToken(certPrinter).balanceOf(investorSafe), 1, "the investor Safe holds the LET");
        assertEq(paymentToken.balanceOf(investorSafe), 0);
    }

    /// @dev This function records the sender as the signer, so the Safe must send it.
    function test_SafeOfficer_SendsTicketThatCreatesItsLetContracts() public {
        (DealManager dealManager,) = _companyWithPrinter();
        bytes32 id = _agreementId(address(dealManager), _parties());
        SafeTestLib.exec(
            vm,
            officerSafe,
            address(dealManager),
            _newContractsTicket(SafeTestLib.sign(vm, officerSafe, _agreementDigest(id, officerSafe, 0), _keys(0, 1))),
            _keys(1, 2)
        );
        assertTrue(registry.hasSigned(id, officerSafe));
    }

    function test_RevertIf_TicketThatCreatesItsLetContracts_TooFewSigners() public {
        (DealManager dealManager,) = _companyWithPrinter();
        bytes32 id = _agreementId(address(dealManager), _parties());
        bytes memory data =
            _newContractsTicket(SafeTestLib.sign(vm, officerSafe, _agreementDigest(id, officerSafe, 0), _keys(0)));
        vm.prank(officerSafe);
        (bool ok, bytes memory result) = address(dealManager).call(data);
        assertFalse(ok);
        assertEq(bytes4(result), CyberAgreementRegistry.SignatureVerificationFailed.selector);
    }

    /*//////////////////////////////////////////////////////////////
                                ParentCo
    //////////////////////////////////////////////////////////////*/

    /// @dev The factory looks for the officer who signed before it checks the company values. So wrong company
    /// values show that it accepted the signer.
    function test_ParentCoOfficerSafe() public {
        CompanyOfficer[] memory officers = new CompanyOfficer[](1);
        officers[0] = _officer();
        BorgAuth auth = new BorgAuth(address(this));
        ParentCoFactory factory = ParentCoFactory(
            address(
                new ERC1967Proxy(
                    address(new ParentCoFactory()),
                    abi.encodeCall(
                        ParentCoFactory.initialize,
                        (address(auth), address(registry), address(1), address(1), address(1), address(1), address(1), address(1))
                    )
                )
            )
        );
        factory.setParentCoOfficers(officers);
        bytes32 digest = factory.escrowAuthorizationHash(officers[0].name, officers[0].contact);

        factory.setParentCoSignatureHash(SafeTestLib.sign(vm, officerSafe, digest, _keys(0)));
        vm.expectRevert(ParentCoFactory.UnauthorizedEscrowSigner.selector);
        _deployThroughParentCo(factory);

        factory.setParentCoSignatureHash(SafeTestLib.sign(vm, officerSafe, digest, _keys(0, 1)));
        vm.expectRevert(ParentCoFactory.GlobalOrPartyValuesMismatch.selector);
        _deployThroughParentCo(factory);
    }

    /*//////////////////////////////////////////////////////////////
                                 helpers
    //////////////////////////////////////////////////////////////*/

    /// @dev External, so that `expectRevert` covers the whole call.
    function propose(DealManager dealManager, address certPrinter, bytes memory signature) external {
        address[] memory printers = new address[](1);
        printers[0] = certPrinter;
        vm.prank(officerSafe);
        dealManager.proposeAndSignDeal(
            printers, address(paymentToken), TICKET, CyberCorpHelper.TEMPLATE_ID, SALT, _globalValues(), _parties(),
            _certificates(), officerSafe, signature, _partyValues(), new address[](0), bytes32(0), START + 7 days
        );
    }

    function _newContractsTicket(bytes memory signature) private view returns (bytes memory) {
        return abi.encodeCall(
            DealManager.proposeAndSignNewCertsDeal,
            (
                SALT, _certData(), CyberCorpHelper.TEMPLATE_ID, _globalValues(), _parties(), TICKET, _partyValues(),
                signature, _certificates(), new address[](0), bytes32(0), START + 7 days, address(paymentToken)
            )
        );
    }

    function _assertCompanyAndRound(address factory) private {
        (address corp, address rm) = _predict(factory);
        (bool ok, bytes memory result) = _deployRound(factory, _keys(0, 1), _keys(1, 2));
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
        (address deployed,,,, address roundManager, bytes32 roundId) =
            abi.decode(result, (address, address, address, address, address, bytes32));
        assertEq(deployed, corp);
        assertEq(roundManager, rm);
        assertTrue(CyberCorp(corp).isCyberCORPOfficer(officerSafe));
        assertEq(RoundManager(rm).getRound(roundId).authorityOfficer, officerSafe);
    }

    function _expectRoundRefused(address factory, uint256[] memory roundKeys, uint256[] memory metadataKeys, bytes4 reason)
        private
    {
        (bool ok, bytes memory result) = _deployRound(factory, roundKeys, metadataKeys);
        assertFalse(ok);
        assertEq(bytes4(result), reason);
    }

    /// @dev A relayer sends the call. Only the two Safe signatures authorize it.
    function _deployRound(address factory, uint256[] memory roundKeys, uint256[] memory metadataKeys)
        private
        returns (bool, bytes memory)
    {
        bytes memory roundSignature = _roundSignature(factory, roundKeys);
        bytes memory metadataSignature = SafeTestLib.sign(
            vm,
            officerSafe,
            CorpFactoryMetadataLib.digest(
                factory == address(pumpFactory) ? "PumpCorpFactory" : "CyberCorpFactory", factory, _metadata()
            ),
            metadataKeys
        );
        bytes memory data = abi.encodeCall(
            CyberCorpFactory.deployCyberCorpAndCreateRound,
            (
                SALT, SecuritySeries.SeriesSeed, COMPANY, "C-Corp", "DE", "contact", "Arbitration", treasury,
                _officer(), new string[](1), new bytes[](1), _certData(), CyberCorpHelper.TEMPLATE_ID,
                address(paymentToken), PRICE_PER_UNIT, VALUATION, _officerValues(), roundSignature,
                metadataSignature, RoundType.FCFS, new address[](0), RAISE_CAP, TICKET, TICKET, START, END, true,
                true, false
            )
        );
        if (factory == address(pumpFactory)) {
            // The two functions take the same arguments.
            bytes4 selector = PumpCorpFactory.deployCyberCorpAndCreateRoundFor.selector;
            assembly ("memory-safe") {
                mstore(add(data, 32), or(selector, and(mload(add(data, 32)), shr(32, not(0)))))
            }
        }
        vm.prank(makeAddr("relayer"));
        return factory.call(data);
    }

    function _metadata() private view returns (CorpFactoryMetadataLib.RoundSupplementalData memory) {
        return CorpFactoryMetadataLib.RoundSupplementalData({
            corpSalt: keccak256(abi.encodePacked(SALT)),
            companyPayable: treasury,
            publicRound: true,
            allowTimedOffers: true,
            restrictEndTimeReduction: false,
            officer: _officer(),
            companyName: COMPANY,
            companyType: "C-Corp",
            companyJurisdiction: "DE",
            companyContactDetails: "contact",
            defaultDisputeResolution: "Arbitration",
            extensionData: new bytes[](1),
            roundPartyValues: _officerValues(),
            legalDetails: new string[](1),
            certData: _certData(),
            conditionAddresses: new address[](0)
        });
    }

    function _predict(address factory) private view returns (address corp, address rm) {
        bytes32 salt = corpFactory.computeDeploymentSalt(
            keccak256(abi.encodePacked(SALT)), COMPANY, "C-Corp", "DE", "contact", "Arbitration", treasury, _officer()
        );
        corp = CyberCorpSingleFactory(corpFactory.cyberCorpSingleFactory()).computeCyberCorpSingleAddress(salt, factory);
        rm = RoundManagerFactory(corpFactory.roundManagerFactory()).computeRoundManagerAddress(salt, factory);
    }

    function _roundSignature(address factory, uint256[] memory signerKeys) private view returns (bytes memory) {
        (address corp, address rm) = _predict(factory);
        bytes32 roundId = CyberCorpHelper.computeRoundId(
            SecuritySeries.SeriesSeed, RAISE_CAP, TICKET, TICKET, RoundType.FCFS, START, END,
            CyberCorpHelper.TEMPLATE_ID, address(paymentToken), PRICE_PER_UNIT, VALUATION, corp
        );
        bytes32 structHash = keccak256(
            abi.encode(
                CyberCorpHelper.ESCROWEDSIGNATUREDATA_TYPEHASH, roundId, uint8(SecuritySeries.SeriesSeed), RAISE_CAP,
                TICKET, TICKET, uint8(RoundType.FCFS), START, END, CyberCorpHelper.TEMPLATE_ID, address(paymentToken),
                PRICE_PER_UNIT, VALUATION, corp
            )
        );
        return SafeTestLib.sign(vm, officerSafe, EIP712Lib.hashTypedData("RoundManager", "1", rm, structHash), signerKeys);
    }

    function _companyWithPrinter() private returns (DealManager, address) {
        (,, address issuance, address dealManager,) =
            CyberCorpHelper.deployCorp(corpFactory, "Safe Tickets", treasury, officerSafe);
        vm.prank(officerSafe);
        address certPrinter = IssuanceManager(issuance).createCertPrinter(
            new string[](0), "Common Stock", "CS", "ipfs://terms", SecurityClass.CommonStock, SecuritySeries.SeriesA,
            address(0), ""
        );
        return (DealManager(dealManager), certPrinter);
    }

    function _deployThroughParentCo(ParentCoFactory factory) private {
        string[] memory globalValues = new string[](6);
        string[] memory partyValues = new string[](2);
        factory.deployCorpContractFor(
            SALT, COMPANY, "C-Corp", "DE", "contact", "Arbitration", treasury, _officer(), bytes32(0), bytes32(0),
            globalValues, partyValues, "", officerSafe
        );
    }

    function _agreementId(address dealManager, address[] memory parties) private pure returns (bytes32) {
        return keccak256(
            abi.encode(CyberCorpHelper.TEMPLATE_ID, SALT, _globalValues(), parties, bytes32(0), dealManager)
        );
    }

    function _agreementDigest(bytes32 id, address signer, uint256 party) private view returns (bytes32) {
        (string memory uri,, string[] memory globalFields, string[] memory partyFields) =
            registry.getTemplateDetails(CyberCorpHelper.TEMPLATE_ID);
        return AgreementDigestLib.digest(
            registry, id, signer, uri, globalFields, partyFields, _globalValues(), _partyValues()[party]
        );
    }

    function _parties() private view returns (address[] memory parties) {
        parties = new address[](2);
        parties[0] = officerSafe;
        parties[1] = investorSafe;
    }

    function _globalValues() private pure returns (string[] memory values) {
        values = new string[](1);
        values[0] = "100000";
    }

    function _partyValues() private view returns (string[][] memory values) {
        values = new string[][](2);
        values[0] = _officerValues();
        values[1] = new string[](2);
        values[1][0] = "Investor Safe";
        values[1][1] = "Purchaser";
    }

    function _officerValues() private view returns (string[] memory values) {
        values = new string[](2);
        values[0] = "Safe Officer";
        values[1] = Strings.toHexString(officerSafe);
    }

    function _officer() private view returns (CompanyOfficer memory) {
        return CompanyOfficer({eoa: officerSafe, name: "Safe Officer", contact: "officer@example.com", title: "CEO"});
    }

    function _certData() private pure returns (CyberCertData[] memory certData) {
        certData = new CyberCertData[](1);
        certData[0] = CyberCertData({
            name: "SEED SAFE",
            symbol: "SEED",
            uri: "ipfs://seed",
            securityClass: SecurityClass.SAFE,
            securitySeries: SecuritySeries.SeriesSeed,
            extension: address(0),
            seriesData: "",
            defaultLegend: new string[](0)
        });
    }

    function _certificates() private pure returns (CertificateDetails[] memory certs) {
        certs = new CertificateDetails[](1);
        certs[0] = CertificateDetails({
            signingOfficerName: "Safe Officer",
            signingOfficerTitle: "CEO",
            investmentAmountUSD: 100_000,
            issuerUSDValuationAtTimeOfInvestment: 5_000_000,
            unitsRepresented: 100_000,
            legalDetails: "",
            extensionData: ""
        });
    }

    function _keys(uint256 a) private view returns (uint256[] memory out) {
        out = new uint256[](1);
        out[0] = keys[a];
    }

    function _keys(uint256 a, uint256 b) private view returns (uint256[] memory out) {
        out = new uint256[](2);
        out[0] = keys[a];
        out[1] = keys[b];
    }
}
