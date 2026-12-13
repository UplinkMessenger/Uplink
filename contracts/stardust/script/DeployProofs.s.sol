// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {RelayProofs} from "../src/RelayProofs.sol";

/// @notice The few Foundry cheatcodes the deploy uses (forge-std is not vendored, as in test/Vm.sol).
interface ProofsScriptVm {
    function envAddress(string calldata name) external view returns (address);
    function envAddress(string calldata name, string calldata delim) external view returns (address[] memory);
    function envOr(string calldata name, uint256 defaultValue) external view returns (uint256);
    function envOr(string calldata name, address defaultValue) external view returns (address);
    function startBroadcast() external;
    function stopBroadcast() external;
}

/// @notice Deploys RelayProofs (GMFB-160; the app's docs/relay_proofs.md, section 9): the watchers' signed days and the
/// day's payouts, posted by the keeper. The constructor's watchers are watchers from the day it is deployed; any named
/// later wait `ROLE_DELAY`.
///
///   PROOFS_KEEPER=0x… PROOFS_WATCHERS=0x…,0x…,… \
///   forge script script/DeployProofs.s.sol --rpc-url https://testnet-rpc.monad.xyz \
///     --mnemonics ~/.config/uplink/stardust/mnemonic.txt --mnemonic-indexes 0 --sender 0x… --broadcast
///
/// PROOFS_KEEPER is the relay's payer key's address (it posts each day). PROOFS_WATCHERS are the watchers' addresses,
/// commas between, each read from its relay (`GET /proofs`, or its start line "signing as 0x…"), signed for this very
/// contract address: work it out first with `cast compute-address <sender> --nonce <its next nonce>`. Optional:
/// PROOFS_OWNER (the sender unless said), PROOFS_QUORUM (5 unless said; at least 2, at most the watchers named).
contract DeployProofs {
    ProofsScriptVm internal constant vm = ProofsScriptVm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    error Mismatch(string what);

    function run() external returns (RelayProofs proofs) {
        address owner = vm.envOr("PROOFS_OWNER", msg.sender);
        address keeper = vm.envAddress("PROOFS_KEEPER");
        address[] memory watchers = vm.envAddress("PROOFS_WATCHERS", ",");
        uint256 quorum = vm.envOr("PROOFS_QUORUM", uint256(5));
        if (quorum < 2 || quorum > watchers.length) revert Mismatch("a quorum of 2 up to the watchers named");
        if (keeper == owner) revert Mismatch("the keeper is a key of its own");
        for (uint256 i = 0; i < watchers.length; i++) {
            if (watchers[i] == keeper || watchers[i] == owner) revert Mismatch("a watcher is a key of its own");
        }
        // Monad's mainnet (143): the owner is a contract (a Safe), never a phrase on a computer (2026-12-11 audit, M3).
        if (block.chainid == 143 && owner.code.length == 0) revert Mismatch("mainnet's owner is a multisig");

        vm.startBroadcast();
        proofs = new RelayProofs(owner, keeper, uint16(quorum), watchers);
        vm.stopBroadcast();

        if (proofs.owner() != owner) revert Mismatch("owner");
        if (proofs.keeper() != keeper) revert Mismatch("keeper");
        if (proofs.quorum() != quorum) revert Mismatch("quorum");
        uint32 today = uint32(block.timestamp / 1 days);
        for (uint256 i = 0; i < watchers.length; i++) {
            if (!proofs.activeOn(watchers[i], today)) revert Mismatch("a watcher from today");
        }
    }
}
