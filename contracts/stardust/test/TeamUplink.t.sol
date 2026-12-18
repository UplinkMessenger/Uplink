// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TeamUplink} from "../src/TeamUplink.sol";
import {DeployTeamUplink} from "../script/DeployTeamUplink.s.sol";
import {TestBase} from "./Vm.sol";

contract TeamUplinkTest is TestBase {
    address first = new DeployTeamUplink().FIRST_ADMIN();
    TeamUplink team = new TeamUplink(address(this), first);

    function testInitialRoleAndScope() public {
        (uint256 chain, address[] memory list) = team.admins();
        assertEq(chain, block.chainid, "wrong chain");
        assertEq(list.length, 1, "unexpected members");
        assertEq(list[0], 0x4Da0e2113680004e1E2589eaA4Fd0Fb4E7105b14, "initial member");
        assertTrue(team.isAdmin(first) && !team.isAdmin(address(this)), "owner is separate");
        vm.prank(first);
        vm.expectRevert();
        team.setAdmin(address(2), true);
    }

    function testGrantAndRemoval() public {
        team.setAdmin(address(2), true);
        team.setAdmin(first, false);
        (, address[] memory list) = team.admins();
        assertEq(list.length, 1, "roster length");
        assertEq(list[0], address(2), "new member");
        assertTrue(!team.isAdmin(first), "removed");
        vm.expectRevert(TeamUplink.InvalidReviewer.selector);
        team.setAdmin(address(2), true);
        vm.expectRevert(TeamUplink.InvalidReviewer.selector);
        team.setAdmin(address(0), true);
        vm.expectRevert(TeamUplink.OwnerRequired.selector);
        team.renounceOwnership();
    }

    function testBoundedRoster() public {
        for (uint160 i = 1; i < 32; i++) team.setAdmin(address(i), true);
        vm.expectRevert(TeamUplink.TooManyAdmins.selector);
        team.setAdmin(address(32), true);
        assertTrue(!team.isAdmin(address(32)), "too many");
    }
}
