// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

/// @notice Team Uplink's plugin reviewers. Ownership alone grants no review rights.
/// Clients read the whole small set in a single call without disclosing a wallet address.
contract TeamUplink is Ownable2Step {
    using EnumerableSet for EnumerableSet.AddressSet;

    uint256 public constant MAX_ADMINS = 32;
    EnumerableSet.AddressSet private reviewers;

    event AdminChanged(address indexed reviewer, bool active);
    error InvalidReviewer();
    error TooManyAdmins();
    error OwnerRequired();

    constructor(address initialOwner, address firstAdmin) Ownable(initialOwner) {
        _add(firstAdmin);
    }

    function isAdmin(address reviewer) external view returns (bool) {
        return reviewers.contains(reviewer);
    }

    function admins() external view returns (uint256 chainId, address[] memory active) {
        return (block.chainid, reviewers.values());
    }

    function setAdmin(address reviewer, bool active) external onlyOwner {
        if (active) {
            _add(reviewer);
        } else {
            if (!reviewers.remove(reviewer)) revert InvalidReviewer();
            emit AdminChanged(reviewer, false);
        }
    }

    function _add(address reviewer) private {
        if (reviewer == address(0) || !reviewers.add(reviewer)) revert InvalidReviewer();
        if (reviewers.length() > MAX_ADMINS) revert TooManyAdmins();
        emit AdminChanged(reviewer, true);
    }

    function renounceOwnership() public pure override {
        revert OwnerRequired();
    }
}
