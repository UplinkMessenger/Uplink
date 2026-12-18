// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TeamUplink} from "../src/TeamUplink.sol";

interface TeamVm {
    function startBroadcast() external;
    function stopBroadcast() external;
}

contract DeployTeamUplink {
    TeamVm internal constant vm = TeamVm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);
    address public constant FIRST_ADMIN = 0x4Da0e2113680004e1E2589eaA4Fd0Fb4E7105b14;
    address public constant OWNER = 0xe988F13E2819251e7D45a15454f6666a3CDee815;

    function run() external returns (TeamUplink team) {
        require(block.chainid == 10143 && msg.sender == OWNER, "Monad testnet owner only");
        vm.startBroadcast();
        team = new TeamUplink(OWNER, FIRST_ADMIN);
        vm.stopBroadcast();
        require(team.owner() == OWNER && team.isAdmin(FIRST_ADMIN), "Wrong team");
    }
}
