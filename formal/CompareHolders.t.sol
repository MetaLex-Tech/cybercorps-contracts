// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {CyberScrip} from "../src/CyberScrip.sol";
import {IHolderLimitTracker} from "../src/interfaces/IHolderLimitTracker.sol";
import {ITransferRestrictionHook} from "../src/interfaces/ITransferRestrictionHook.sol";
import {BorgAuth} from "../src/libs/auth.sol";
import {MockLookThroughBadge} from "../test/CyberCertPrinterTest.t.sol";
import {HolderLimitTrackerTest} from "../test/HolderLimitTracker.t.sol";
import {MockTransferHook} from "../test/mock/MockTransferHook.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Test} from "forge-std/Test.sol";

contract CompareTracker is HolderLimitTrackerTest {
    function testLeanTracker() public {
        _accredit(alice);
        _accredit(carol);
        uint256[20][] memory rows = abi.decode(vm.readFileBinary("test/res/tracker.bin"), (uint256[20][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[20] memory r = rows[i];
            uint256 id = 100 + r[1];
            if (r[0] == 0) {
                _attach();
            } else if (r[0] == 1) {
                _detach();
            } else if (r[0] == 2) {
                tracker.backfill(address(printer), r[1]);
            } else if (r[0] == 3) {
                _mint(id, holders[r[2] - 1]);
            } else if (r[0] == 4) {
                _assign(id, holders[r[2] - 1]);
            } else if (r[0] == 5) {
                _void(id);
            } else if (r[0] == 6) {
                _unvoid(id);
            } else if (r[0] == 7) {
                _label(id, r[2] == 1);
            } else if (r[0] == 8) {
                _mark(holders[r[1] - 1], r[2] == 1);
            } else {
                assertEq(r[0], 9);
                tracker.syncLot(address(printer), id);
            }
            (bool attached, uint64 gen,, uint256 cursor, uint256 target, bool ready) =
                tracker.backfillState(address(printer));
            assertEq(attached, r[3] == 1);
            assertEq(gen, r[4]);
            assertEq(cursor, r[5]);
            assertEq(target, r[6]);
            assertEq(ready, r[7] == 1);
            IHolderLimitTracker.Counts memory c = _counts();
            assertEq(c.total, r[8], vm.toString(i));
            assertEq(c.nonAccredited, r[9], vm.toString(i));
            assertEq(c.totalExcludingPlan, r[10], vm.toString(i));
            assertEq(c.nonAccreditedExcludingPlan, r[11], vm.toString(i));
            for (uint256 j; j < 4; ++j) {
                IHolderLimitTracker.HolderRecord memory h = _rec(holders[j]);
                assertEq(h.liveLots, r[12 + 2 * j]);
                assertEq(h.planLots, r[13 + 2 * j]);
            }
        }
    }
}

contract CompareScrip is Test {
    CyberScrip private token;
    MockTransferHook private hook;

    function setUp() public {
        hook = new MockTransferHook();
        ITransferRestrictionHook[] memory hooks = new ITransferRestrictionHook[](1);
        hooks[0] = hook;
        bytes memory data = abi.encodeCall(
            CyberScrip.initialize,
            (address(new BorgAuth(address(this))), address(102), address(this), "Test", "T", hooks, true, true, true)
        );
        token = CyberScrip(address(new ERC1967Proxy(address(new CyberScrip()), data)));
    }

    function who(uint256 i) private pure returns (address) {
        return i == 0 ? address(0) : address(uint160(1000 + i));
    }

    function perform(uint256 op, address src, address dst, uint256 n) external {
        if (op == 0) {
            token.mint(dst, n);
        } else if (op == 1) {
            token.burnFrom(src, n);
        } else if (op == 2) {
            vm.prank(src);
            require(token.transfer(dst, n));
        } else if (op == 3) {
            token.forceTransfer(src, dst, n);
        } else if (op == 4) {
            token.forceBurn(src, n);
        } else if (op == 5) {
            token.setMaxHolderCount(n);
        } else if (op == 6) {
            token.setFrozen(src, n == 1);
        } else if (op == 7) {
            hook.setAllowTransfers(n == 1);
        } else if (op == 8) {
            token.disableFreeze();
        } else if (op == 9) {
            token.disableForceTransfer();
        } else if (op == 10) {
            token.disableForceBurn();
        } else {
            revert("bad action");
        }
    }

    function testLeanScrip() public {
        uint256[16][] memory rows = abi.decode(vm.readFileBinary("test/res/scrip.bin"), (uint256[16][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[16] memory r = rows[i];
            address src = who(r[1]);
            address dst = who(r[2]);
            assertEq(token.canTransfer(src, dst, r[3]), r[4] == 1);
            (bool ok,) = address(this).call(abi.encodeCall(this.perform, (r[0], src, dst, r[3])));
            assertEq(ok, r[5] == 1, vm.toString(i));
            assertEq(token.maxHolderCount(), r[6]);
            assertEq(token.holderCount(), r[7]);
            assertEq(token.remainingSlots(), r[8]);
            assertEq(token.totalSupply(), r[9]);
            assertEq(token.canForceTransfer(), r[10] == 1);
            assertEq(token.canForceBurn(), r[11] == 1);
            assertEq(token.canFreeze(), r[12] == 1);
            for (uint256 j; j < 3; ++j) {
                assertEq(token.balanceOf(who(j + 1)), r[13 + j]);
            }
        }
    }
}

contract CompareTally is HolderLimitTrackerTest {
    function ownerAt(uint256 n) private pure returns (address) {
        return address(uint160(0x1000 + n));
    }

    function testLeanTally() public {
        vm.warp(100);
        MockLookThroughBadge facts = new MockLookThroughBadge();
        vm.prank(address(issuanceManager));
        printer.setLookThroughBadge(address(facts));
        uint256[9][] memory rows = abi.decode(vm.readFileBinary("test/res/tally.bin"), (uint256[9][]));
        for (uint256 i; i < rows.length; ++i) {
            uint256[9] memory r = rows[i];
            address who = ownerAt(r[1]);
            if (r[0] == 0) {
                _mint(r[1], who);
            } else if (r[0] == 1) {
                printer.resyncHolder(who);
            } else if (r[0] == 2) {
                _void(r[1]);
            } else if (r[0] == 3) {
                _unvoid(r[1]);
            } else if (r[0] == 4) {
                facts.setBo(who, uint32(r[2]));
                facts.setUs(who, r[3] != 0);
                facts.setExpiry(who, uint64(r[4]));
            } else if (r[0] == 5) {
                uint256 size;
                for (uint256 j = r[1]; j > 0; j /= 10) {
                    ++size;
                }
                address[] memory batch = new address[](size);
                for (uint256 j; j < size; ++j) {
                    batch[j] = ownerAt((r[1] / (10 ** j)) % 10);
                }
                printer.resyncHolders(batch);
            } else {
                assertEq(r[0], 6);
                vm.warp(r[4]);
            }
            assertEq(vm.getBlockTimestamp(), r[5]);
            assertEq(printer.lookThroughHolderCount(), r[6], vm.toString(i));
            assertEq(printer.usLookThroughHolderCount(), r[7], vm.toString(i));
            assertEq(printer.usTallyExpiry(), r[8], vm.toString(i));
        }
    }
}
