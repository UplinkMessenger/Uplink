// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {Hashes} from "@openzeppelin/contracts/utils/cryptography/Hashes.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @title RelayProofs: what relays saw of each other, a day at a time, and what was paid for it (GMFB-160)
/// @notice The design is docs/relay_proofs.md. In short:
///
/// - **Watchers** are relays the owner names (at first Uplink's 20 official relays), each with a secp256k1 key of its
///   own that never leaves it. A watcher looks at every claimed relay every ten minutes, as rewards.dart does, and at
///   the end of each UTC day makes a Merkle tree of what it saw: one `Observation` leaf per relay looked at. It signs
///   the tree's root (EIP-712 `DayRoot`).
/// - **The keeper** (the relay that pays relay rewards, uplink-main, sending from its payer key) gathers the day's
///   signed roots, pays only relays that at least `quorum` watchers saw up, and posts the day here in one call: every
///   watcher's root, checked here against its signature and its being a watcher that day, folded into one
///   `watchersRoot`; and the root of the day's `Payout` leaves, one per claimed relay, paid or not.
/// - **Anyone** can then check a payout: the leaves are published by the keeper at `/proofs/<day>` and by each watcher
///   at `/proofs/watch/<day>`; `verifyObservation`, `verifyPayout` and `seenCount` check them against what is here.
///
/// What this contract holds the keeper to, and what it can't: a day is posted once and never changed; only roots a
/// watcher of that day signed get in, each watcher at most once; a day that paid anything has at least `quorum`
/// watchers' roots. It can't see what was paid (Stardust is minted by the bridge, not here): a payout leaf that pays a
/// relay fewer than `quorum` of the posted watchers saw up is a lie anyone can show with `seenCount`, and the relay's
/// pay is held 30 days so it can be taken back (docs/relay_proofs.md, "What a checker does").
///
/// Roles: the owner (a multisig on mainnet, handed over in two steps) names and removes watchers, names the keeper and
/// sets the quorum. Whatever makes payouts easier waits `ROLE_DELAY`: a new watcher, a new keeper, a lower quorum.
/// Whatever makes them harder is at once: removing a watcher or the keeper, raising the quorum.
contract RelayProofs is EIP712, Ownable2Step {
    /// @notice A watcher's signed root for one day.
    struct SignedRoot {
        address watcher;
        bytes32 root;
        uint32 leaves;
        bytes sig;
    }

    /// @notice What one watcher saw of one relay in one day: `looks` times asked, `up` of them answered and signed by
    /// the relay's own key; `linked` of the looks the relay was linked to the watcher; `carried` bytes passed between
    /// them over that link.
    struct Observation {
        bytes16 relay;
        uint16 looks;
        uint16 up;
        uint16 linked;
        uint64 carried;
    }

    /// @notice What the keeper paid one claimed relay for one day (whole Stardust), and what it was paid from: how many
    /// of the posted watchers saw it up, and the keeper's own count (looks, answers, established people carried for,
    /// and their bytes that counted).
    struct Payout {
        bytes16 relay;
        uint64 amount;
        uint16 seen;
        uint16 probes;
        uint16 up;
        uint16 people;
        uint64 counted;
    }

    /// @notice One watcher's evidence for `seenCount`: its root (proved in the day's `watchersRoot`) and its leaf for
    /// the relay asked about (proved in that root).
    struct Seen {
        address watcher;
        bytes32 root;
        uint32 leaves;
        bytes32[] rootProof;
        Observation observation;
        bytes32[] proof;
    }

    /// @notice A day as posted.
    struct Day {
        bytes32 watchersRoot;
        bytes32 payoutRoot;
        uint32 watchers;
        uint32 payouts;
        uint64 total;
        uint64 postedAt;
    }

    /// @notice A watcher is one for the days `fromDay <= day < untilDay` (`untilDay` 0: no end). Days are UTC days
    /// since 1970 (`block.timestamp / 1 days`).
    struct Watcher {
        uint32 fromDay;
        uint32 untilDay;
    }

    /// @notice What a watcher signs. The relay (lib/relay_proofs.dart) signs exactly this type.
    bytes32 public constant DAY_ROOT_TYPEHASH = keccak256("DayRoot(uint32 day,address watcher,bytes32 root,uint32 leaves)");

    /// @notice The three kinds of leaf, each hashed with its own type hash first, and twice (OpenZeppelin's advice, so a
    /// leaf is never 64 bytes that could pass for an inner node), so no leaf of one kind can pass for another.
    bytes32 public constant WATCHER_LEAF = keccak256("WatcherRoot(uint32 day,address watcher,bytes32 root,uint32 leaves)");
    bytes32 public constant OBSERVATION_LEAF =
        keccak256("Observation(uint32 day,address watcher,bytes16 relay,uint16 looks,uint16 up,uint16 linked,uint64 carried)");
    bytes32 public constant PAYOUT_LEAF =
        keccak256("Payout(uint32 day,bytes16 relay,uint64 amount,uint16 seen,uint16 probes,uint16 up,uint16 people,uint64 counted)");

    /// @notice A watcher saw a relay up on a day where it looked at least `MIN_LOOKS` times (half a day of looks every
    /// ten minutes) and at least `UP_BPS` / 10,000 of them were answered: rewards.dart's own 90%.
    uint16 public constant MIN_LOOKS = 72;
    uint16 public constant UP_BPS = 9000;

    /// @notice The fewest watchers that must see a relay up, ever: no relay can vouch for itself alone.
    uint16 public constant LEAST_QUORUM = 2;

    /// @notice How long changes that make paying easier wait, and how long after that they may still be accepted.
    uint256 public constant ROLE_DELAY = 7 days;
    uint256 public constant ROLE_WINDOW = 30 days;

    /// @notice How many days after it ends a day may still be posted, and the most watchers in one day.
    uint32 public constant LATE_DAYS = 7;
    uint256 public constant MOST_WATCHERS = 64;

    /// @notice Who posts days: the keeper's payer key. Nobody while it is taken away.
    address public keeper;
    address public pendingKeeper;
    uint256 public pendingKeeperAt;

    /// @notice How many watchers must see a relay up for it to be paid, and a lower one proposed.
    uint16 public quorum;
    uint16 public pendingQuorum;
    uint256 public pendingQuorumAt;

    /// @notice The last day posted. Days are posted in order, each once.
    uint32 public lastDay;

    mapping(address watcher => Watcher) public watchers;
    mapping(uint32 day => Day) internal _days;

    event DayPosted(uint32 indexed day, bytes32 watchersRoot, bytes32 payoutRoot, uint32 watchers, uint32 payouts, uint64 total);
    event RootPosted(uint32 indexed day, address indexed watcher, bytes32 root, uint32 leaves);
    event WatcherProposed(address indexed watcher, uint32 fromDay);
    event WatcherRemoved(address indexed watcher, uint32 untilDay);
    event KeeperProposed(address indexed next, uint256 at);
    event KeeperChanged(address indexed previous, address indexed next);
    event QuorumProposed(uint16 quorum, uint256 at);
    event QuorumChanged(uint16 quorum);

    error ZeroAddress();
    error NotKeeper(address caller);
    error DayNotOver(uint32 day);
    error DayTooOld(uint32 day);
    error DayPostedAlready(uint32 day);
    error TooManyWatchers(uint256 n);
    error WatchersOutOfOrder(address watcher);
    error NotWatcher(address watcher, uint32 day);
    error BadSignature(address watcher);
    error BelowQuorum(uint256 watchers, uint16 quorum);
    error QuorumTooLow(uint16 quorum);
    error NothingProposed();
    error NotReady(uint256 at);
    error Expired(uint256 at);
    error OwnerRequired();
    error NamedBefore(address watcher);
    error NotNamed(address watcher);
    error PayoutsDontAgree(uint32 payouts, uint64 total, bytes32 payoutRoot);

    /// @param owner_ The multisig.
    /// @param keeper_ The keeper's payer key, posting days.
    /// @param quorum_ How many watchers must see a relay up, at least `LEAST_QUORUM`.
    /// @param watchers_ The first watchers, watchers from today (the owner's further ones wait `ROLE_DELAY`).
    constructor(address owner_, address keeper_, uint16 quorum_, address[] memory watchers_)
        EIP712("Uplink Relay Proofs", "1")
        Ownable(owner_)
    {
        if (keeper_ == address(0)) revert ZeroAddress();
        if (quorum_ < LEAST_QUORUM) revert QuorumTooLow(quorum_);
        keeper = keeper_;
        quorum = quorum_;
        uint32 today = _today();
        for (uint256 i = 0; i < watchers_.length; i++) {
            if (watchers_[i] == address(0)) revert ZeroAddress();
            if (watchers[watchers_[i]].fromDay != 0) revert NamedBefore(watchers_[i]);
            watchers[watchers_[i]] = Watcher({fromDay: today, untilDay: 0});
            emit WatcherProposed(watchers_[i], today);
        }
        emit KeeperChanged(address(0), keeper_);
        emit QuorumChanged(quorum_);
    }

    // --- posting -----------------------------------------------------------------------------------------------------

    /// @notice Posts a day that has ended: every watcher's signed root, in rising order of watcher address, and the
    /// root of the day's payouts. Only the keeper; each day once, in order, at most `LATE_DAYS` late.
    function postDay(uint32 day, SignedRoot[] calldata roots, bytes32 payoutRoot, uint32 payouts, uint64 total) external {
        if (msg.sender != keeper || keeper == address(0)) revert NotKeeper(msg.sender);
        uint32 today = _today();
        if (day >= today) revert DayNotOver(day);
        if (day + LATE_DAYS < today) revert DayTooOld(day);
        if (day <= lastDay) revert DayPostedAlready(day);
        if (roots.length > MOST_WATCHERS) revert TooManyWatchers(roots.length);
        if (total > 0 && roots.length < quorum) revert BelowQuorum(roots.length, quorum);

        bytes32[] memory leaves = new bytes32[](roots.length);
        address previous = address(0);
        for (uint256 i = 0; i < roots.length; i++) {
            SignedRoot calldata r = roots[i];
            if (r.watcher <= previous) revert WatchersOutOfOrder(r.watcher);
            previous = r.watcher;
            if (!activeOn(r.watcher, day)) revert NotWatcher(r.watcher, day);
            (address got, ECDSA.RecoverError e,) = ECDSA.tryRecover(dayRootDigest(day, r.watcher, r.root, r.leaves), r.sig);
            if (e != ECDSA.RecoverError.NoError || got != r.watcher) revert BadSignature(r.watcher);
            leaves[i] = watcherLeaf(day, r.watcher, r.root, r.leaves);
            emit RootPosted(day, r.watcher, r.root, r.leaves);
        }
        // A day with no payout rows pays nothing and has no root; a day with rows has their root.
        if (payouts == 0 ? (total != 0 || payoutRoot != bytes32(0)) : payoutRoot == bytes32(0)) {
            revert PayoutsDontAgree(payouts, total, payoutRoot);
        }
        bytes32 watchersRoot = rootOf(leaves);
        _days[day] = Day({
            watchersRoot: watchersRoot,
            payoutRoot: payoutRoot,
            watchers: uint32(roots.length),
            payouts: payouts,
            total: total,
            postedAt: uint64(block.timestamp)
        });
        lastDay = day;
        emit DayPosted(day, watchersRoot, payoutRoot, uint32(roots.length), payouts, total);
    }

    // --- checking ----------------------------------------------------------------------------------------------------

    /// @notice A day as posted (all zero where it wasn't).
    function dayOf(uint32 day) external view returns (Day memory) {
        return _days[day];
    }

    function watchersRootOf(uint32 day) external view returns (bytes32) {
        return _days[day].watchersRoot;
    }

    function payoutRootOf(uint32 day) external view returns (bytes32) {
        return _days[day].payoutRoot;
    }

    /// @notice Whether `watcher` is a watcher on `day`.
    function activeOn(address watcher, uint32 day) public view returns (bool) {
        Watcher memory w = watchers[watcher];
        if (w.fromDay == 0) return false;
        return w.fromDay <= day && (w.untilDay == 0 || day < w.untilDay);
    }

    /// @notice Whether `watcher`'s root for `day` was posted (proved by `rootProof` in the day's `watchersRoot`) and
    /// holds `o` (proved by `proof`).
    function verifyObservation(
        uint32 day,
        address watcher,
        bytes32 root,
        uint32 leaves,
        bytes32[] calldata rootProof,
        Observation calldata o,
        bytes32[] calldata proof
    ) public view returns (bool) {
        bytes32 posted = _days[day].watchersRoot;
        if (_days[day].postedAt == 0) return false;
        if (!MerkleProof.verifyCalldata(rootProof, posted, watcherLeaf(day, watcher, root, leaves))) return false;
        return MerkleProof.verifyCalldata(proof, root, observationLeaf(day, watcher, o));
    }

    /// @notice Whether `p` is in the day's posted payouts.
    function verifyPayout(uint32 day, Payout calldata p, bytes32[] calldata proof) external view returns (bool) {
        if (_days[day].postedAt == 0) return false;
        return MerkleProof.verifyCalldata(proof, _days[day].payoutRoot, payoutLeaf(day, p));
    }

    /// @notice How many of the day's posted watchers saw `relay` up, from their evidence: each must be proved, be for
    /// `relay`, and come in rising order of watcher address (so none counts twice). Reverts on evidence that doesn't
    /// prove; counts only observations that meet `MIN_LOOKS` and `UP_BPS`.
    function seenCount(uint32 day, bytes16 relay, Seen[] calldata evidence) external view returns (uint256 n) {
        address previous = address(0);
        for (uint256 i = 0; i < evidence.length; i++) {
            Seen calldata s = evidence[i];
            if (s.watcher <= previous) revert WatchersOutOfOrder(s.watcher);
            previous = s.watcher;
            require(s.observation.relay == relay, "another relay");
            require(verifyObservation(day, s.watcher, s.root, s.leaves, s.rootProof, s.observation, s.proof), "not proved");
            if (sawUp(s.observation)) n++;
        }
    }

    /// @notice Whether one observation counts as seeing its relay up.
    function sawUp(Observation calldata o) public pure returns (bool) {
        return o.looks >= MIN_LOOKS && o.up <= o.looks && uint256(o.up) * 10_000 >= uint256(o.looks) * UP_BPS;
    }

    // --- hashing (the relay's lib/relay_proofs.dart makes the same) -------------------------------------------------

    function dayRootDigest(uint32 day, address watcher, bytes32 root, uint32 leaves) public view returns (bytes32) {
        return _hashTypedDataV4(keccak256(abi.encode(DAY_ROOT_TYPEHASH, day, watcher, root, leaves)));
    }

    function watcherLeaf(uint32 day, address watcher, bytes32 root, uint32 leaves) public pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(WATCHER_LEAF, day, watcher, root, leaves))));
    }

    function observationLeaf(uint32 day, address watcher, Observation calldata o) public pure returns (bytes32) {
        return keccak256(
            bytes.concat(keccak256(abi.encode(OBSERVATION_LEAF, day, watcher, o.relay, o.looks, o.up, o.linked, o.carried)))
        );
    }

    function payoutLeaf(uint32 day, Payout calldata p) public pure returns (bytes32) {
        return keccak256(
            bytes.concat(
                keccak256(abi.encode(PAYOUT_LEAF, day, p.relay, p.amount, p.seen, p.probes, p.up, p.people, p.counted))
            )
        );
    }

    /// @notice The root of `leaves` as the relay builds it: level by level, each pair hashed in sorted order
    /// (OpenZeppelin's commutative hash, so `MerkleProof` checks its proofs), an odd last one carried up as it is. No
    /// leaves: zero. Changes `leaves` in place.
    function rootOf(bytes32[] memory leaves) public pure returns (bytes32) {
        uint256 n = leaves.length;
        if (n == 0) return bytes32(0);
        while (n > 1) {
            uint256 m = 0;
            for (uint256 i = 0; i < n; i += 2) {
                leaves[m++] = i + 1 < n ? Hashes.commutativeKeccak256(leaves[i], leaves[i + 1]) : leaves[i];
            }
            n = m;
        }
        return leaves[0];
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    // --- the owner ---------------------------------------------------------------------------------------------------

    /// @notice Names a watcher, a watcher from `ROLE_DELAY` from now. An address is named once, ever: naming it again
    /// would rewrite the days it was one (and `activeOn` for days already posted). A watcher back after removal signs
    /// with a new key.
    function proposeWatcher(address watcher) external onlyOwner {
        if (watcher == address(0)) revert ZeroAddress();
        if (watchers[watcher].fromDay != 0) revert NamedBefore(watcher);
        uint32 from = uint32((block.timestamp + ROLE_DELAY) / 1 days) + 1;
        watchers[watcher] = Watcher({fromDay: from, untilDay: 0});
        emit WatcherProposed(watcher, from);
    }

    /// @notice A watcher no longer, at once: for every day not yet posted. Days posted keep their roots. Once: a second
    /// removal would move the end of its days.
    function removeWatcher(address watcher) external onlyOwner {
        Watcher storage w = watchers[watcher];
        if (w.fromDay == 0 || w.untilDay != 0) revert NotNamed(watcher);
        uint32 until = lastDay + 1;
        if (w.fromDay >= until) until = w.fromDay; // never was one: never is
        w.untilDay = until;
        emit WatcherRemoved(watcher, until);
    }

    /// @notice A new keeper, from `ROLE_DELAY` from now: `acceptKeeper` then makes it the keeper.
    function proposeKeeper(address next) external onlyOwner {
        if (next == address(0)) revert ZeroAddress();
        pendingKeeper = next;
        pendingKeeperAt = block.timestamp + ROLE_DELAY;
        emit KeeperProposed(next, pendingKeeperAt);
    }

    function acceptKeeper() external onlyOwner {
        if (pendingKeeper == address(0)) revert NothingProposed();
        if (block.timestamp < pendingKeeperAt) revert NotReady(pendingKeeperAt);
        if (block.timestamp > pendingKeeperAt + ROLE_WINDOW) revert Expired(pendingKeeperAt + ROLE_WINDOW);
        emit KeeperChanged(keeper, pendingKeeper);
        keeper = pendingKeeper;
        pendingKeeper = address(0);
        pendingKeeperAt = 0;
    }

    /// @notice No keeper, at once: nothing is posted until a new one is accepted.
    function dropKeeper() external onlyOwner {
        emit KeeperChanged(keeper, address(0));
        keeper = address(0);
        pendingKeeper = address(0);
        pendingKeeperAt = 0;
    }

    /// @notice A higher quorum is at once; a lower one waits `ROLE_DELAY`, then `acceptQuorum`.
    function setQuorum(uint16 q) external onlyOwner {
        if (q < LEAST_QUORUM) revert QuorumTooLow(q);
        if (q >= quorum) {
            quorum = q;
            pendingQuorum = 0;
            pendingQuorumAt = 0;
            emit QuorumChanged(q);
            return;
        }
        pendingQuorum = q;
        pendingQuorumAt = block.timestamp + ROLE_DELAY;
        emit QuorumProposed(q, pendingQuorumAt);
    }

    function acceptQuorum() external onlyOwner {
        if (pendingQuorum == 0) revert NothingProposed();
        if (block.timestamp < pendingQuorumAt) revert NotReady(pendingQuorumAt);
        if (block.timestamp > pendingQuorumAt + ROLE_WINDOW) revert Expired(pendingQuorumAt + ROLE_WINDOW);
        quorum = pendingQuorum;
        pendingQuorum = 0;
        pendingQuorumAt = 0;
        emit QuorumChanged(quorum);
    }

    /// @notice The owner is never given up: without one no watcher could be removed.
    function renounceOwnership() public pure override {
        revert OwnerRequired();
    }

    function _today() internal view returns (uint32) {
        return uint32(block.timestamp / 1 days);
    }
}
