// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CapitalizationManager as Cap} from "../CapitalizationManager.sol";
import {GovernanceManager as Gov} from "../GovernanceManager.sol";
import {IGovernedCompany, IGovernedIssuance} from "../interfaces/ICorporateGovernance.sol";
import {CorporateActions as Actions} from "./CorporateActions.sol";

/// @notice Read-only summaries for the webapp. No storage, owner or proxy, and no contract relies on it,
/// so a new version can replace it without a company upgrade.
/// @dev Pages stop at the end of the list. An offset past the end returns an empty page.
contract GovernanceLens {
    struct Overview {
        bool installed; // Both managers exist
        bool active; // A governing body has accepted
        bool formationPending;
        address governingBody;
        address pendingBody;
        uint64 pendingDeadline;
        address capitalizationManager;
        address governanceManager;
        uint256 governanceEpoch;
        uint256 classCount;
        uint256 printerCount;
        uint256 proposalCount;
        Cap.Phase splitPhase;
        uint256 splitProposal; // Zero when no split is in progress
        uint256 splitClass;
    }

    struct Limit {
        uint256 id;
        Cap.Status status;
        uint256 authorized;
        uint256 outstanding;
        uint256 reserved;
        // Zero unless enforced, capped and not splitting. Check status before reading it as "full".
        uint256 room;
    }

    struct PrinterView {
        address printer;
        Limit class;
        Limit series; // id is zero without a legal series
        uint256 certificateUnits;
        uint256 scripBackingUnits;
        uint256 treasuryUnits;
        // Each of these must be zero before beginSplit.
        uint256 openEscrowLots;
        uint256 committedUnits;
        uint256 encumberedUnits;
        bool readyToSplit;
        bool splitting;
    }

    struct TallyView {
        uint256 affirmative;
        uint256 eligible;
        uint256 scale;
        bool passed;
        Gov.Participation viewerChoice;
    }

    struct ProposalView {
        uint256 id;
        Gov.Proposal proposal;
        Gov.State state;
        Actions.Policy policy;
        TallyView[] tallies;
        bool needsBodyApproval;
        uint256 executableAt; // Zero until approved
    }

    /// @notice First page of everything. Proposals are newest first.
    function summary(address corp, address viewer, uint256 limit)
        external
        view
        returns (Overview memory o, Limit[] memory c, PrinterView[] memory p, ProposalView[] memory v)
    {
        o = overview(corp);
        if (!o.installed) return (o, c, p, v);
        c = _classes(o, 0, limit);
        p = _printers(corp, o, 0, limit);
        v = _proposals(o, viewer, 0, limit);
    }

    /// @notice Company state. Companies without governance, including older versions, return installed = false.
    function overview(address corp) public view returns (Overview memory o) {
        if (corp.code.length == 0) return o;
        IGovernedCompany company = IGovernedCompany(corp);
        try company.governanceManager() returns (address governance) {
            o.governanceManager = governance;
        } catch {
            return o;
        }
        if (o.governanceManager == address(0)) return o;
        o.installed = true;
        o.capitalizationManager = company.capitalizationManager();
        o.active = company.governanceActive();
        o.formationPending = company.formationPending();
        o.governingBody = company.governingBody();
        (o.pendingBody,, o.pendingDeadline) = IPendingBody(corp).pendingGoverningBody();
        Gov gm = Gov(o.governanceManager);
        o.governanceEpoch = gm.governanceEpoch();
        o.proposalCount = gm.proposalCount();
        IGovernedIssuance im = IGovernedIssuance(company.issuanceManager());
        o.classCount = im.getSecurityClassCount();
        o.printerCount = im.printersLength();
        Cap cm = Cap(o.capitalizationManager);
        o.splitPhase = cm.phase();
        if (o.splitPhase != Cap.Phase.Idle) {
            o.splitProposal = cm.splitProposal();
            (Cap.SplitTerms memory terms,,,,) = cm.splits(o.splitProposal);
            o.splitClass = terms.classId;
        }
    }

    function classes(address corp, uint256 offset, uint256 limit) external view returns (Limit[] memory) {
        return _classes(overview(corp), offset, limit);
    }

    function printers(address corp, uint256 offset, uint256 limit) external view returns (PrinterView[] memory) {
        return _printers(corp, overview(corp), offset, limit);
    }

    /// @param viewer Wallet whose recorded choices to show, or zero
    function proposals(address corp, address viewer, uint256 offset, uint256 limit)
        external
        view
        returns (ProposalView[] memory)
    {
        return _proposals(overview(corp), viewer, offset, limit);
    }

    function _size(uint256 total, uint256 offset, uint256 limit) private pure returns (uint256) {
        if (offset >= total) return 0;
        return total - offset < limit ? total - offset : limit;
    }

    function _classes(Overview memory o, uint256 offset, uint256 limit) private view returns (Limit[] memory list) {
        list = new Limit[](_size(o.classCount, offset, limit));
        for (uint256 i; i < list.length; ++i) {
            uint256 id = offset + i + 1;
            list[i] = _limit(o, false, id, id);
        }
    }

    function _limit(Overview memory o, bool series, uint256 id, uint256 classId)
        private
        view
        returns (Limit memory l)
    {
        if (id == 0) return l;
        Cap cm = Cap(o.capitalizationManager);
        l.id = id;
        (l.status, l.authorized, l.outstanding, l.reserved) = series ? cm.seriesCaps(id) : cm.classCaps(id);
        uint256 used = l.outstanding + l.reserved;
        // Partial totals during setup or a split are not capacity.
        if (o.active && o.splitClass != classId && l.status == Cap.Status.Capped && used < l.authorized) {
            l.room = l.authorized - used;
        }
    }

    function _printers(address corp, Overview memory o, uint256 offset, uint256 limit)
        private
        view
        returns (PrinterView[] memory list)
    {
        list = new PrinterView[](_size(o.printerCount, offset, limit));
        if (list.length == 0) return list;
        IGovernedIssuance im = IGovernedIssuance(IGovernedCompany(corp).issuanceManager());
        for (uint256 i; i < list.length; ++i) {
            list[i] = _printer(o, im.printers(offset + i));
        }
    }

    function _printer(Overview memory o, address printer) private view returns (PrinterView memory v) {
        Cap cm = Cap(o.capitalizationManager);
        v.printer = printer;
        uint256 classId;
        uint256 seriesId;
        (
            classId,
            seriesId,
            ,
            ,
            v.certificateUnits,
            v.scripBackingUnits,
            v.committedUnits,
            v.encumberedUnits,
            ,
            v.treasuryUnits
        ) = cm.printers(printer);
        // Not attached yet
        if (classId == 0) return v;
        v.class = _limit(o, false, classId, classId);
        v.series = _limit(o, true, seriesId, classId);
        v.openEscrowLots = cm.pendingLots(printer);
        v.splitting = o.splitClass == classId;
        v.readyToSplit = o.active && v.openEscrowLots == 0 && v.committedUnits == 0 && v.encumberedUnits == 0;
    }

    function _proposals(Overview memory o, address viewer, uint256 offset, uint256 limit)
        private
        view
        returns (ProposalView[] memory list)
    {
        list = new ProposalView[](_size(o.proposalCount, offset, limit));
        for (uint256 i; i < list.length; ++i) {
            list[i] = _proposal(Gov(o.governanceManager), viewer, o.proposalCount - offset - i);
        }
    }

    function _proposal(Gov gm, address viewer, uint256 id) private view returns (ProposalView memory v) {
        v.id = id;
        v.proposal = gm.proposals(id);
        v.state = gm.state(id);
        v.policy = gm.proposalPolicy(id);
        v.needsBodyApproval = v.state == Gov.State.Open && v.policy.body && v.proposal.bodyApproval == 0;
        // The stored policy lists exactly one requirement per tally.
        v.tallies = new TallyView[](v.policy.requirements.length);
        for (uint256 i; i < v.tallies.length; ++i) {
            TallyView memory t = v.tallies[i];
            (t.affirmative, t.eligible, t.scale, t.passed,) = gm.tally(id, i);
            t.viewerChoice = gm.participation(id, i, viewer);
        }
        if (v.state == Gov.State.Approved) {
            v.executableAt = v.policy.delay
                + (
                    v.tallies.length == 0
                        ? v.proposal.bodyApproval
                        : v.proposal.passedAt != 0 ? v.proposal.passedAt : v.proposal.close
                );
        }
    }
}

interface IPendingBody {
    function pendingGoverningBody() external view returns (address, bytes32, uint64);
}
