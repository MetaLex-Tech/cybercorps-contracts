// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CompanyModule} from "./governance/CompanyModule.sol";
import "./interfaces/ICorporateGovernance.sol";
import {ILedgerEntryToken} from "./interfaces/ILedgerEntryToken.sol";

import {ISplitIssuance, ISplitPrinter} from "./governance/SplitLedger.sol";
import {SplitMath} from "./governance/SplitMath.sol";

interface ISplitDeals {
    function forceCancelOfferForSplit(bytes32 offer) external;
}

interface IOpeningCommitments {
    function seedCommitments(bytes32 roundId, bytes32[] calldata agreements) external;
}

interface IRegisterReader is IGovernedIssuance {
    function getCertScripUnitVault(address printer) external view returns (uint256, uint256);
}

/// @notice Charter authorizations and legal identities for a single company.
/// @dev All amounts are underlying wad units. Encumbrances are already issued and consume no new capacity.
contract CapitalizationManager is CompanyModule {
    enum Status {
        Undeclared,
        Uncapped,
        Capped
    }

    struct SupplyCap {
        Status status;
        uint256 authorized;
        uint256 outstanding;
        uint256 reserved;
    }

    struct Printer {
        uint256 classId;
        uint256 seriesId;
        uint256 target;
        uint256 cursor;
        uint256 raw;
        uint256 assets;
        uint256 reserved;
        uint256 encumbered;
        uint256 pending;
        uint256 treasury;
    }

    struct Lot {
        address owner;
        uint256 units;
        uint256 encumbered;
    }

    error UnknownPrinter();
    error InvalidScope();
    error IncompleteRegister();
    error CapExceeded(bool series, uint256 id, uint256 limit, uint256 used);
    error InvalidReservation();
    error Locked();

    event AuthorizedUnitsChanged(
        bool indexed series,
        uint256 indexed id,
        Status previousStatus,
        uint256 previous,
        Status status,
        uint256 authorized,
        uint256 indexed proposal
    );
    event PrinterRegistered(address indexed printer, uint256 indexed classId, uint256 indexed seriesId, uint256 target);
    event ScopeChanged(
        address indexed printer, uint256 oldClass, uint256 oldSeries, uint256 newClass, uint256 newSeries
    );
    event BackfillProgress(address indexed printer, uint256 cursor, uint256 target);
    event CommitmentChanged(address indexed printer, bytes32 indexed key, uint256 units);
    event SeriesDefined(uint256 indexed id, uint256 indexed classId);

    mapping(uint256 => SupplyCap) public classCaps;
    mapping(uint256 => SupplyCap) public seriesCaps;
    mapping(uint256 => uint256) public parentClass;
    mapping(address => Printer) public printers;
    mapping(address => mapping(uint256 => Lot)) public lots;
    mapping(address => mapping(bytes32 => uint256)) public commitments;
    mapping(address => bool) public historicalEscrow;
    mapping(address => uint256) public pendingLots;
    uint256 public registered;
    uint256 public incomplete;
    uint256 public declaredClasses;
    uint256 public invalidCaps;
    mapping(uint256 => bool) internal locked;
    uint64 public constant SPLIT_ABORT_TIMEOUT = 14 days;
    address transient private settlingPrinter;
    uint256 transient private settlingUnits;

    struct Conversion {
        uint64 time;
        uint64 numerator;
        uint64 denominator;
    }

    mapping(bytes32 => Conversion[]) private conversions;

    event ConversionChanged(
        bool indexed series,
        uint256 indexed source,
        uint256 indexed targetClass,
        uint64 numerator,
        uint64 denominator,
        uint256 proposal
    );

    function setConversion(
        bool series,
        uint256 source,
        uint256 targetClass,
        uint64 numerator,
        uint64 denominator,
        uint256 proposal
    ) external authority(proposal) {
        _checkClass(series ? parentClass[source] : source);
        _checkClass(targetClass);
        if (denominator == 0 || numerator == 0) revert InvalidConfiguration();
        if (conversions[keccak256(abi.encode(series, source, targetClass))].length == 0) {
            if (pairs.length == 64) revert InvalidConfiguration();
            pairs.push(ConversionKey(series, source, targetClass));
        }
        conversions[keccak256(abi.encode(series, source, targetClass))].push(
            Conversion(uint64(block.timestamp), numerator, denominator)
        );
        emit ConversionChanged(series, source, targetClass, numerator, denominator, proposal);
    }

    function conversionAt(bool series, uint256 source, uint256 targetClass, uint64 time)
        external
        view
        returns (uint64, uint64)
    {
        Conversion[] storage a = conversions[keccak256(abi.encode(series, source, targetClass))];
        uint256 lo;
        uint256 hi = a.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (a[mid].time <= time) lo = mid + 1;
            else hi = mid;
        }
        if (lo == 0) return (0, 0);
        return (a[lo - 1].numerator, a[lo - 1].denominator);
    }

    function governance() public view returns (address) {
        return company.governanceManager();
    }

    function _issuance() private view returns (IRegisterReader) {
        return IRegisterReader(company.issuanceManager());
    }

    modifier authority(uint256 proposal) {
        if (active) {
            if (msg.sender != governance() || proposal == 0) revert Unauthorized();
        } else {
            if (!company.isGovernanceConfigurator(msg.sender) || proposal != 0) revert Unauthorized();
            _commitSetup();
        }
        _;
    }

    function addHistoricalEscrow(address escrow) external configuring {
        if (registered != 0 || escrow == address(0)) revert InvalidConfiguration();
        historicalEscrow[escrow] = true;
    }

    function _escrow(address holder) private view returns (bool) {
        return holder != address(0)
            && (holder == company.dealManager() || holder == company.roundManager() || historicalEscrow[holder]);
    }

    function _checkClass(uint256 id) private view {
        if (id == 0 || id > _issuance().getSecurityClassCount()) revert InvalidScope();
        if (locked[id]) revert Locked();
    }

    function declareClassCap(uint256 id, Status status, uint256 amount, uint256 proposal)
        external
        authority(proposal)
    {
        _checkClass(id);
        if (classCaps[id].status == Status.Undeclared) ++declaredClasses;
        _declare(false, id, status, amount, proposal);
    }

    function defineSeries(uint256 id, uint256 classId, Status status, uint256 amount, uint256 proposal)
        external
        authority(proposal)
    {
        _checkClass(classId);
        if (id == 0 || id > type(uint128).max || parentClass[id] != 0) revert InvalidScope();
        parentClass[id] = classId;
        emit SeriesDefined(id, classId);
        _declare(true, id, status, amount, proposal);
    }

    function declareSeriesCap(uint256 id, Status status, uint256 amount, uint256 proposal)
        external
        authority(proposal)
    {
        _checkClass(parentClass[id]);
        _declare(true, id, status, amount, proposal);
    }

    function _declare(bool series, uint256 id, Status status, uint256 amount, uint256 proposal) internal {
        if (status == Status.Undeclared || (status == Status.Uncapped && amount != 0)) revert InvalidConfiguration();
        SupplyCap storage cap = series ? seriesCaps[id] : classCaps[id];
        bool invalid = _over(cap);
        emit AuthorizedUnitsChanged(series, id, cap.status, cap.authorized, status, amount, proposal);
        cap.status = status;
        cap.authorized = amount;
        _check(cap, series, id, invalid);
    }

    function _over(SupplyCap storage cap) private view returns (bool) {
        return cap.status == Status.Capped && cap.outstanding + cap.reserved > cap.authorized;
    }

    // During preparation the ledger must continue to work. Count invalid books so activation stays bounded.
    function _check(SupplyCap storage cap, bool series, uint256 id, bool wasOver) private {
        bool over = _over(cap);
        if (active) {
            if (cap.status == Status.Undeclared) revert InvalidScope();
            if (over) revert CapExceeded(series, id, cap.authorized, cap.outstanding + cap.reserved);
        } else if (wasOver != over) {
            if (over) ++invalidCaps;
            else --invalidCaps;
        }
    }

    function _change(bool series, uint256 id, uint256 oldUnits, uint256 newUnits, bool reservation) internal {
        SupplyCap storage cap = series ? seriesCaps[id] : classCaps[id];
        bool invalid = _over(cap);
        if (reservation) cap.reserved = cap.reserved - oldUnits + newUnits;
        else cap.outstanding = cap.outstanding - oldUnits + newUnits;
        _check(cap, series, id, invalid);
    }

    function _account(Printer storage p, uint256 prior, uint256 next, bool reservation) private {
        if (prior == next) return;
        _change(false, p.classId, prior, next, reservation);
        if (p.seriesId != 0) _change(true, p.seriesId, prior, next, reservation);
    }

    function _activate() internal view override {
        IRegisterReader im = _issuance();
        if (
            registered != im.printersLength() || incomplete != 0 || invalidCaps != 0 || declaredClasses == 0
                || declaredClasses != im.getSecurityClassCount()
        ) revert IncompleteRegister();
    }

    function attach(uint256 index, uint256 seriesId) external configuring {
        IRegisterReader im = _issuance();
        im.attachPrinter(im.printers(index), seriesId);
    }

    function _membership(address printer, uint256 classId, uint256 seriesId) private {
        _checkClass(classId);
        if (seriesId != 0 && parentClass[seriesId] != classId) revert InvalidScope();
        if (active && classCaps[classId].status == Status.Undeclared) revert InvalidScope();
        Printer storage p = printers[printer];
        p.classId = classId;
        p.seriesId = seriesId;
        IGovernanceCheckpoints(governance()).setMembership(printer, classId, seriesId);
    }

    function registerPrinter(address printer, uint256 classId, uint256 seriesId) external {
        if (
            msg.sender != company.issuanceManager() || printers[printer].classId != 0
                || IGovernedPrinter(printer).capitalizationManager() != address(this)
        ) revert Unauthorized();
        _membership(printer, classId, seriesId);
        Printer storage p = printers[printer];
        inventory.push(printer);
        currentSplitEpoch[printer] = classEpoch[classId];
        ++registered;
        p.target = ILedgerEntryToken(printer).totalSupply();
        if (p.target != 0) ++incomplete;
        (uint256 assets,) = _issuance().getCertScripUnitVault(printer);
        _account(p, 0, assets, false);
        p.assets = assets;
        emit PrinterRegistered(printer, classId, seriesId, p.target);
    }

    function onPrinterClassChanged(address printer, uint256 classId, uint256 seriesId) external {
        if (msg.sender != company.issuanceManager()) revert Unauthorized();
        Printer storage p = _printer(printer);
        if (p.classId != classId && (classEpoch[p.classId] != 0 || classEpoch[classId] != 0)) revert InvalidScope();
        emit ScopeChanged(printer, p.classId, p.seriesId, classId, seriesId);
        uint256 total = p.raw + p.assets;
        _account(p, total, 0, false);
        _account(p, p.reserved, 0, true);
        _membership(printer, classId, seriesId);
        _account(p, 0, total, false);
        _account(p, 0, p.reserved, true);
    }

    function _printer(address printer) internal view returns (Printer storage p) {
        p = printers[printer];
        if (p.classId == 0) revert UnknownPrinter();
        if (locked[p.classId] || (!active && company.formationPending())) revert Locked();
    }

    function requireUnlocked(address printer) external view {
        _printer(printer);
    }

    function backfill(address printer, uint256 count) external {
        Printer storage p = _printer(printer);
        if (count == 0 || count > 100) revert InvalidConfiguration();
        if (p.cursor == p.target) return;
        uint256 end = p.target - p.cursor > count ? p.cursor + count : p.target;
        while (p.cursor < end) {
            uint256 id = ILedgerEntryToken(printer).tokenByIndex(p.cursor++);
            (address owner, uint256 units, uint256 reserved) = IGovernedPrinter(printer).lotState(id);
            _lot(p, printer, id, owner, units, reserved);
        }
        if (p.cursor == p.target) --incomplete;
        emit BackfillProgress(printer, p.cursor, p.target);
    }

    function onLotUnitsChange(uint256 id, address owner, uint256 units, uint256 reserved, address operator) external {
        // Only the escrow's terminal delivery or void may retire its pending balance, and only
        // issuance mints (or the escrow itself) may introduce a lot into escrow pending balance.
        Lot storage old = lots[msg.sender][id];
        if (
            active
                && (
                    (_escrow(old.owner) && (old.units != units || old.owner != owner) && operator != old.owner)
                        || (
                            _escrow(owner) && owner != old.owner && operator != owner
                                && (operator != company.issuanceManager() || old.owner != address(0))
                        )
                )
        ) {
            revert Unauthorized();
        }
        if (preparing(msg.sender) && reserved > old.encumbered) revert Locked();
        _lot(_printer(msg.sender), msg.sender, id, owner, units, reserved);
    }

    function _lot(Printer storage p, address printer, uint256 id, address owner, uint256 units, uint256 reserved)
        private
    {
        Lot storage lot = lots[printer][id];
        p.encumbered = p.encumbered - lot.encumbered + reserved;
        lot.encumbered = reserved;
        if (lot.owner == owner && lot.units == units) return;
        _account(p, lot.units, units, false);
        p.raw = p.raw - lot.units + units;
        bool wasPending = _escrow(lot.owner);
        bool isPending = _escrow(owner);
        if (wasPending) {
            p.pending -= lot.units;
            --pendingLots[printer];
        }
        if (isPending) {
            if (!wasPending && preparing(printer)) {
                if (owner != company.roundManager() || printer != settlingPrinter || units != settlingUnits) {
                    revert Locked();
                }
                // Explicit zero assignments avoid solc 0.8.28 via-IR `delete` transient-storage bug (fixed in 0.8.34).
                settlingPrinter = address(0);
                settlingUnits = 0;
            }
            p.pending += units;
            ++pendingLots[printer];
        }
        if (lot.owner == address(company)) p.treasury -= lot.units;
        if (owner == address(company)) p.treasury += units;
        IGovernanceCheckpoints(governance()).checkpoint(
            printer,
            wasPending || lot.owner == address(company) ? address(0) : lot.owner,
            lot.units,
            isPending || owner == address(company) ? address(0) : owner,
            units
        );
        lot.owner = owner;
        lot.units = units;
    }

    function onVaultSync(address printer, uint256 assets) external {
        if (msg.sender != company.issuanceManager()) revert Unauthorized();
        // A non-attached printer may still operate during a staggered migration.
        if (!active && printers[printer].classId == 0) return;
        Printer storage p = _printer(printer);
        _account(p, p.assets, assets, false);
        p.assets = assets;
    }

    function seedCommitments(bytes32 roundId, bytes32[] calldata agreements) external configuring {
        IOpeningCommitments(company.roundManager()).seedCommitments(roundId, agreements);
    }

    function reserve(address printer, bytes32 key, uint256 units) external {
        if (msg.sender != company.roundManager()) revert Unauthorized();
        if (preparing(printer)) revert Locked();
        if (units == 0 || commitments[printer][key] != 0) revert InvalidReservation();
        Printer storage p = _printer(printer);
        commitments[printer][key] = units;
        p.reserved += units;
        _account(p, 0, units, true);
        emit CommitmentChanged(printer, key, units);
    }

    function release(address printer, bytes32 key) external {
        _release(printer, key);
    }

    function releaseForSettlement(address printer, bytes32 key) external {
        uint256 units = _release(printer, key);
        if (preparing(printer)) {
            if (settlingPrinter != address(0)) revert InvalidReservation();
            settlingPrinter = printer;
            settlingUnits = units;
        }
    }

    function _release(address printer, bytes32 key) private returns (uint256 units) {
        if (msg.sender != company.roundManager()) revert Unauthorized();
        units = commitments[printer][key];
        if (units == 0) revert InvalidReservation();
        Printer storage p = _printer(printer);
        delete commitments[printer][key];
        p.reserved -= units;
        _account(p, units, 0, true);
        emit CommitmentChanged(printer, key, 0);
    }

    function available(address printer) external view returns (bool ready, Status status, uint256 room) {
        Printer storage p = printers[printer];
        if (!active || p.classId == 0 || preparing(printer)) return (false, Status.Undeclared, 0);
        SupplyCap storage c = classCaps[p.classId];
        SupplyCap storage s = seriesCaps[p.seriesId];
        status = c.status;
        if (status == Status.Capped) room = c.authorized - c.outstanding - c.reserved;
        if (s.status == Status.Capped) {
            uint256 seriesRoom = s.authorized - s.outstanding - s.reserved;
            if (status != Status.Capped || seriesRoom < room) room = seriesRoom;
            status = Status.Capped;
        }
        return (true, status, room);
    }

    enum Phase {
        Idle,
        Preparing,
        Validating,
        Applying
    }

    struct SplitTerms {
        uint128 classId;
        uint64 numerator;
        uint64 denominator;
        // Undeclared means keep the existing declaration, never clear it.
        Status newStatus;
        uint256 authorized;
    }

    struct ClassSplitRecord {
        SplitTerms terms;
        uint64 started;
        uint64 lockedAt;
        uint64 finished;
        bool aborted;
    }

    struct ConversionKey {
        bool series;
        uint256 source;
        uint256 target;
    }

    struct SplitProgress {
        uint256 supply;
        uint256 raw;
        uint256 assets;
        uint256 claims;
        uint256 processed;
        uint256 treasury;
    }

    Phase public phase;
    uint256 public splitProposal;
    uint256 public printerCursor;
    uint256 public lotCursor;
    bool public wrote;
    mapping(uint256 => ClassSplitRecord) public splits;
    mapping(uint256 => mapping(address => SplitProgress)) public progress;
    mapping(uint256 => uint256) public classEpoch;
    mapping(address => uint256) public currentSplitEpoch;
    mapping(uint256 => uint256) public projectedClass;
    mapping(uint256 => mapping(uint256 => uint256)) public projectedSeries;

    event SplitRemainder(
        uint256 indexed proposal,
        address indexed printer,
        uint256 tokenId,
        bool pool,
        uint256 remainder,
        uint64 denominator
    );

    address[] private inventory;
    ConversionKey[] private pairs;
    uint256[] private windows;

    error SplitState();
    error OpenObligations(address printer);

    event SplitPrepared(uint256 indexed proposal, uint256 indexed classId, uint64 numerator, uint64 denominator);
    event SplitPhase(uint256 indexed proposal, Phase phase);
    event SplitEnded(uint256 indexed proposal, bool aborted, uint256 epoch);

    function scopeOf(address printer) external view returns (uint256, uint256) {
        Printer storage p = _printer(printer);
        return (p.classId, p.seriesId);
    }

    function preparing(address printer) public view returns (bool) {
        return phase != Phase.Idle && printers[printer].classId == splits[splitProposal].terms.classId;
    }

    /// @notice Intermediate writes cannot serve as record dates. The finishing timestamp closes normally.
    function validRecordDate(uint64 time) external view returns (bool) {
        uint256 lo;
        uint256 hi = windows.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (splits[windows[mid]].lockedAt <= time) lo = mid + 1;
            else hi = mid;
        }
        if (lo == 0) return true;
        ClassSplitRecord storage record = splits[windows[lo - 1]];
        return record.aborted || (record.finished != 0 && record.finished <= time);
    }

    function prepareSplit(SplitTerms calldata terms, uint256 proposal) external {
        if (!active || msg.sender != governance()) revert Unauthorized();
        if (phase != Phase.Idle || proposal == 0 || splits[proposal].started != 0) revert SplitState();
        _checkClass(terms.classId);
        if (terms.newStatus != Status.Capped && terms.authorized != 0) revert InvalidConfiguration();
        SplitMath.scale(0, terms.numerator, terms.denominator);
        splitProposal = proposal;
        splits[proposal].terms = terms;
        splits[proposal].started = uint64(block.timestamp);
        phase = Phase.Preparing;
        emit SplitPrepared(proposal, terms.classId, terms.numerator, terms.denominator);
    }

    function forceCancelOfferForSplit(bytes32 offer) external {
        if (phase != Phase.Preparing) revert SplitState();
        ISplitDeals(company.dealManager()).forceCancelOfferForSplit(offer);
    }

    function _adjustConversion(ConversionKey storage pair, SplitTerms memory t, bool publish) private {
        uint256 source = pair.series ? parentClass[pair.source] : pair.source;
        if (source == pair.target || (source != t.classId && pair.target != t.classId)) return;
        Conversion[] storage history = conversions[keccak256(abi.encode(pair.series, pair.source, pair.target))];
        Conversion storage prior = history[history.length - 1];
        bool target = pair.target == t.classId;
        (uint256 n, uint256 d) = SplitMath.multiply(
            prior.numerator,
            prior.denominator,
            target ? t.numerator : t.denominator,
            target ? t.denominator : t.numerator
        );
        if (n > type(uint64).max || d > type(uint64).max) revert InvalidConfiguration();
        if (publish) {
            history.push(Conversion(uint64(block.timestamp), uint64(n), uint64(d)));
            emit ConversionChanged(pair.series, pair.source, pair.target, uint64(n), uint64(d), splitProposal);
        }
    }

    /// @dev Inventory and conversion pairs are bounded at configuration. No loop walks holders.
    function beginSplit() external {
        if (phase != Phase.Preparing) revert SplitState();
        SplitTerms memory t = splits[splitProposal].terms;
        locked[t.classId] = true;
        for (uint256 i; i < inventory.length; ++i) {
            address printer = inventory[i];
            Printer storage p = printers[printer];
            if (p.classId != t.classId) continue;
            if (pendingLots[printer] != 0 || p.reserved != 0 || p.encumbered != 0) revert OpenObligations(printer);
            SplitProgress storage work = progress[splitProposal][printer];
            work.supply = ILedgerEntryToken(printer).totalSupply();
            work.assets =
                ISplitIssuance(company.issuanceManager()).splitVault(printer, 0, t.numerator, t.denominator, 0);
            if (work.assets != SplitMath.scale(p.assets, t.numerator, t.denominator)) revert IncompleteRegister();
        }
        for (uint256 i; i < pairs.length; ++i) {
            _adjustConversion(pairs[i], t, false);
        }
        splits[splitProposal].lockedAt = uint64(block.timestamp);
        windows.push(splitProposal);
        phase = Phase.Validating;
        emit SplitPhase(splitProposal, phase);
    }

    function abortSplit() external {
        if (phase == Phase.Idle || wrote) revert SplitState();
        if (
            msg.sender != company.governingBody() && !company.isGovernanceOfficer(msg.sender)
                && block.timestamp < uint256(splits[splitProposal].started) + SPLIT_ABORT_TIMEOUT
        ) revert Unauthorized();
        _endSplit(true);
    }

    function validateSplitBatch(uint256 count) external {
        if (phase != Phase.Validating) revert SplitState();
        _batch(count, false);
    }

    function processSplitBatch(uint256 count) external {
        if (phase != Phase.Applying) revert SplitState();
        _batch(count, true);
    }

    function _batch(uint256 count, bool applyUnits) private {
        if (count == 0 || count > 100) revert SplitState();
        SplitTerms memory t = splits[splitProposal].terms;
        ISplitIssuance im = ISplitIssuance(company.issuanceManager());
        while (printerCursor < inventory.length && count != 0) {
            address printer = inventory[printerCursor];
            Printer storage p = printers[printer];
            SplitProgress storage work = progress[splitProposal][printer];
            if (p.classId != t.classId || lotCursor == work.supply) {
                if (p.classId == t.classId) {
                    if (work.claims > work.assets || (applyUnits && work.processed != work.raw)) {
                        revert IncompleteRegister();
                    }
                    if (!applyUnits) {
                        uint256 projected = work.raw + work.assets;
                        projectedClass[splitProposal] += projected;
                        if (p.seriesId != 0) {
                            uint256 used = projectedSeries[splitProposal][p.seriesId] + projected;
                            SupplyCap storage series = seriesCaps[p.seriesId];
                            if (series.status == Status.Capped && used > series.authorized) {
                                revert CapExceeded(true, p.seriesId, series.authorized, used);
                            }
                            projectedSeries[splitProposal][p.seriesId] = used;
                        }
                    }
                }
                ++printerCursor;
                lotCursor = 0;
                continue;
            }
            // v5 has append-only enumeration. Capture the actual token ID, including voided lots.
            uint256 id = ILedgerEntryToken(printer).tokenByIndex(lotCursor++);
            uint256 original = ILedgerEntryToken(printer).getActiveCertificateDetails(id).unitsRepresented;
            uint256 units = SplitMath.scale(original, t.numerator, t.denominator);
            Lot storage lot = lots[printer][id];
            uint256 live = SplitMath.scale(lot.units, t.numerator, t.denominator);
            if (!applyUnits) {
                uint256 claim = im.splitVault(printer, id, t.numerator, t.denominator, 1);
                if (claim > type(uint256).max - units) revert InvalidConfiguration();
                work.raw += live;
                if (lot.owner == address(company)) work.treasury += live;
                work.claims += claim;
            } else {
                wrote = true;
                uint256 remainder = mulmod(original, t.numerator, t.denominator);
                if (remainder != 0) emit SplitRemainder(splitProposal, printer, id, false, remainder, t.denominator);
                im.splitVault(printer, id, t.numerator, t.denominator, 2);
                ISplitPrinter(printer).rewriteSplitUnits(id, units);
                work.processed += live;
                if (lot.owner != address(company) && lot.units != 0) {
                    IGovernanceCheckpoints(governance()).checkpoint(printer, lot.owner, lot.units, lot.owner, live);
                }
                lot.units = live;
            }
            --count;
        }
        if (printerCursor != inventory.length) return;
        printerCursor = 0;
        if (!applyUnits) {
            SupplyCap storage cap = classCaps[t.classId];
            Status status = t.newStatus == Status.Undeclared ? cap.status : t.newStatus;
            uint256 limit = t.newStatus == Status.Undeclared ? cap.authorized : t.authorized;
            uint256 projected = projectedClass[splitProposal];
            if (status == Status.Capped && projected > limit) revert CapExceeded(false, t.classId, limit, projected);
            phase = Phase.Applying;
            emit SplitPhase(splitProposal, phase);
        } else {
            _publish(t, im);
        }
    }

    function _publish(SplitTerms memory t, ISplitIssuance im) private {
        uint256 total;
        for (uint256 i; i < inventory.length; ++i) {
            address printer = inventory[i];
            Printer storage p = printers[printer];
            if (p.classId != t.classId) continue;
            SplitProgress storage work = progress[splitProposal][printer];
            p.raw = work.raw;
            uint256 residual = mulmod(p.assets, t.numerator, t.denominator);
            if (residual != 0) emit SplitRemainder(splitProposal, printer, 0, true, residual, t.denominator);
            p.assets = im.splitVault(printer, 0, t.numerator, t.denominator, 3);
            p.treasury = work.treasury;
            total += p.raw + p.assets;
            ++currentSplitEpoch[printer];
            if (p.seriesId != 0) seriesCaps[p.seriesId].outstanding = projectedSeries[splitProposal][p.seriesId];
        }
        for (uint256 i; i < pairs.length; ++i) {
            _adjustConversion(pairs[i], t, true);
        }
        SupplyCap storage cap = classCaps[t.classId];
        if (total != projectedClass[splitProposal]) revert IncompleteRegister();
        cap.outstanding = total;
        if (t.newStatus != Status.Undeclared) _declare(false, t.classId, t.newStatus, t.authorized, splitProposal);
        ++classEpoch[t.classId];
        _endSplit(false);
    }

    function _endSplit(bool aborted) private {
        ClassSplitRecord storage record = splits[splitProposal];
        record.finished = uint64(block.timestamp);
        record.aborted = aborted;
        locked[record.terms.classId] = false;
        emit SplitEnded(splitProposal, aborted, classEpoch[record.terms.classId]);
        phase = Phase.Idle;
        lotCursor = 0;
        printerCursor = 0;
        wrote = false;
    }
}
