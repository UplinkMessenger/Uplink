// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {Hashes} from "@openzeppelin/contracts/utils/cryptography/Hashes.sol";

import {RelayProofs} from "../src/RelayProofs.sol";
import {TestBase} from "./Vm.sol";

/// @notice RelayProofs (GMFB-160, docs/relay_proofs.md): a day goes on once, in order, only with roots its watchers
/// signed, and what anyone checks against it holds. The first test is held to the vector the relay's
/// test/relay_proofs_test.dart is: the bytes the relay's own code makes are what this contract takes.
contract RelayProofsTest is TestBase {
    address internal constant OWNER = address(0x0E);
    address internal constant KEEPER = address(0x7E);
    address internal constant STRANGER = address(0x5A);

    // As the bridge's tests: Anvil's first account puts its first contract here.
    address internal constant ANVIL_FIRST = 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266;
    address internal constant SHARED = 0x5FbDB2315678afecb367f032d93F642f64180aa3;

    // 2026-01-01, day 20454, and its noon.
    uint32 internal constant DAY = 20454;
    uint256 internal constant DAY_START = uint256(DAY) * 1 days;

    bytes16 internal constant AA = 0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;
    bytes16 internal constant BB = 0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb;

    RelayProofs internal proofs;
    address internal w2;
    address internal w3;
    address internal w4;

    function setUp() public {
        vm.warp(DAY_START + 12 hours);
        w2 = vm.addr(2);
        w3 = vm.addr(3);
        w4 = vm.addr(4);
        address[] memory ws = new address[](3);
        ws[0] = w2;
        ws[1] = w3;
        ws[2] = w4;
        proofs = new RelayProofs(OWNER, KEEPER, 2, ws);
    }

    // --- helpers ---------------------------------------------------------------------------------------------------

    function _obs(bytes16 relay, uint16 looks, uint16 up) internal pure returns (RelayProofs.Observation memory) {
        return RelayProofs.Observation({relay: relay, looks: looks, up: up, linked: looks, carried: 0});
    }

    /// The two observations every watcher here makes: AA up 140 of 144, BB up 10 of 144.
    function _twoObs() internal pure returns (RelayProofs.Observation[] memory o) {
        o = new RelayProofs.Observation[](2);
        o[0] = RelayProofs.Observation({relay: AA, looks: 144, up: 140, linked: 144, carried: 123456});
        o[1] = RelayProofs.Observation({relay: BB, looks: 144, up: 10, linked: 0, carried: 0});
    }

    function _rootOfObs(RelayProofs p, uint32 day, address watcher, RelayProofs.Observation[] memory o)
        internal
        view
        returns (bytes32)
    {
        bytes32[] memory leaves = new bytes32[](o.length);
        for (uint256 i = 0; i < o.length; i++) {
            leaves[i] = this.obsLeaf(p, day, watcher, o[i]);
        }
        return p.rootOf(leaves);
    }

    // Through an external call, so memory goes in as calldata.
    function obsLeaf(RelayProofs p, uint32 day, address watcher, RelayProofs.Observation calldata o) external pure returns (bytes32) {
        return p.observationLeaf(day, watcher, o);
    }

    function _signed(RelayProofs p, uint256 key, uint32 day, bytes32 root, uint32 leaves)
        internal
        view
        returns (RelayProofs.SignedRoot memory)
    {
        address w = vm.addr(key);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, p.dayRootDigest(day, w, root, leaves));
        return RelayProofs.SignedRoot({watcher: w, root: root, leaves: leaves, sig: abi.encodePacked(r, s, v)});
    }

    /// Roots from the watchers of `keys`, sorted by address.
    function _roots(uint256[] memory keys, uint32 day) internal view returns (RelayProofs.SignedRoot[] memory out) {
        out = new RelayProofs.SignedRoot[](keys.length);
        for (uint256 i = 0; i < keys.length; i++) {
            out[i] = _signed(proofs, keys[i], day, _rootOfObs(proofs, day, vm.addr(keys[i]), _twoObs()), 2);
        }
        for (uint256 i = 1; i < out.length; i++) {
            for (uint256 j = i; j > 0 && out[j - 1].watcher > out[j].watcher; j--) {
                (out[j - 1], out[j]) = (out[j], out[j - 1]);
            }
        }
    }

    function _keys(uint256 a, uint256 b) internal pure returns (uint256[] memory k) {
        k = new uint256[](2);
        k[0] = a;
        k[1] = b;
    }

    function _post(RelayProofs.SignedRoot[] memory roots, uint32 day, uint64 total) internal {
        vm.prank(KEEPER);
        proofs.postDay(day, roots, keccak256("payouts"), 2, total);
    }

    // --- the shared vector -----------------------------------------------------------------------------------------

    function test_theDayTheRelayMadeIsTaken() public {
        vm.chainId(10143);
        vm.warp(DAY_START + 1 hours);
        address[] memory ws = new address[](2);
        ws[0] = w2;
        ws[1] = w3;
        vm.prank(ANVIL_FIRST);
        RelayProofs p = new RelayProofs(OWNER, KEEPER, 2, ws);
        assertEq(address(p), SHARED, "deployed where the vector says");
        assertEq(p.domainSeparator(), 0x672b99d026eee43d188bf0346f4fcafc60f86a83f238f97a6c586dd9f2912a4b, "domain");

        RelayProofs.Observation[] memory o = _twoObs();
        assertEq(this.obsLeaf(p, DAY, w2, o[0]), 0xa3ada616f716fe3b2ff897118a55d78fdf6707902b48cb5bfff521f2249a9507, "a leaf");
        bytes32 root2 = _rootOfObs(p, DAY, w2, o);
        assertEq(root2, 0x02b6935052340a302ad8372d0a05ba7079cfd285c6e7552c73ce918718916e18, "a watcher's root");
        assertEq(p.dayRootDigest(DAY, w2, root2, 2), 0xeec70d9c65c1034aad5ca6151b822f40aef2a1ebe0b57f3e67b263d2b172197f, "what it signs");

        RelayProofs.Payout memory pay = RelayProofs.Payout({relay: AA, amount: 21, seen: 2, probes: 144, up: 140, people: 3, counted: 10 << 20});
        assertEq(this.payLeaf(p, DAY, pay), 0x502fa005fb19ec32f8f19952607ad32127e865b6e07ca68e702d357bce1699aa, "a payout leaf");

        // The relay's own call, signatures and all (relay key 2 and 3, by RFC 6979 as the relay signs).
        vm.warp(DAY_START + 1 days + 30 minutes);
        vm.prank(KEEPER);
        (bool ok,) = address(p).call(
            hex"d04716aa0000000000000000000000000000000000000000000000000000000000004fe600000000000000000000000000000000000000000000000000000000000000a0a7ef442c0ab84568e57d196fd13dc55835bfde77fe5249e39d5d45dd4861ac95000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000150000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000004000000000000000000000000000000000000000000000000000000000000001400000000000000000000000002b5ad5c4795c026514f8317c7a215e218dccd6cf02b6935052340a302ad8372d0a05ba7079cfd285c6e7552c73ce918718916e18000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000800000000000000000000000000000000000000000000000000000000000000041e3b5442f91644363cb00f54da62f1fe0d2c4b627a99f76a940df00787ad40a3167b1aca5916be9737c345f2facd07c407de2cdf214d42d165c7ceac8ea51cbae1c000000000000000000000000000000000000000000000000000000000000000000000000000000000000006813eb9362372eef6200f3b1dbc3f819671cba6966ce174fbed46a908e9b77c6eaba2e0741fc34ca8a38c1fde006504be1da4c29000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000800000000000000000000000000000000000000000000000000000000000000041c0a559557cda4c2e4b831269d5500340319d3abfff5ff8a3cb1ed608391d9fb41ae1a7768818efee55791cd30709abecb21a14a6de9a22664dad3659c3789b011c00000000000000000000000000000000000000000000000000000000000000"
        );
        assertTrue(ok, "the relay's post went through");
        assertEq(p.watchersRootOf(DAY), 0x87d52780778bb71ab4b96f8478b191fc3855f8de65749374b995b84eb864f168, "the watchers' root");
        assertEq(p.payoutRootOf(DAY), 0xa7ef442c0ab84568e57d196fd13dc55835bfde77fe5249e39d5d45dd4861ac95, "the payouts' root");
        assertEq(uint256(p.lastDay()), DAY, "last day");

        // And anyone can show AA was seen up by both, BB by neither.
        bytes32 root3 = _rootOfObs(p, DAY, w3, o);
        RelayProofs.Seen[] memory ev = new RelayProofs.Seen[](2);
        (address lo, bytes32 loRoot, address hi, bytes32 hiRoot) = w2 < w3 ? (w2, root2, w3, root3) : (w3, root3, w2, root2);
        ev[0] = _seen(p, lo, loRoot, hi, hiRoot, o, 0);
        ev[1] = _seen(p, hi, hiRoot, lo, loRoot, o, 0);
        assertEq(p.seenCount(DAY, AA, ev), 2, "AA seen by two");
        ev[0] = _seen(p, lo, loRoot, hi, hiRoot, o, 1);
        ev[1] = _seen(p, hi, hiRoot, lo, loRoot, o, 1);
        assertEq(p.seenCount(DAY, BB, ev), 0, "BB by none");

        RelayProofs.Payout memory none = RelayProofs.Payout({relay: BB, amount: 0, seen: 0, probes: 144, up: 10, people: 0, counted: 0});
        bytes32[] memory pp = new bytes32[](1);
        pp[0] = this.payLeaf(p, DAY, none);
        assertTrue(this.checkPayout(p, DAY, pay, pp), "AA's payout is in the day");
        pay.amount = 22;
        assertTrue(!this.checkPayout(p, DAY, pay, pp), "another amount is not");
    }

    function payLeaf(RelayProofs p, uint32 day, RelayProofs.Payout calldata pay) external pure returns (bytes32) {
        return p.payoutLeaf(day, pay);
    }

    function checkPayout(RelayProofs p, uint32 day, RelayProofs.Payout calldata pay, bytes32[] calldata proof) external view returns (bool) {
        return p.verifyPayout(day, pay, proof);
    }

    /// Evidence from watcher `w` (whose root is `root`) in a two-watcher day, for its `i`th observation.
    function _seen(RelayProofs p, address w, bytes32 root, address other, bytes32 otherRoot, RelayProofs.Observation[] memory o, uint256 i)
        internal
        view
        returns (RelayProofs.Seen memory s)
    {
        s.watcher = w;
        s.root = root;
        s.leaves = 2;
        s.rootProof = new bytes32[](1);
        s.rootProof[0] = p.watcherLeaf(DAY, other, otherRoot, 2);
        s.observation = o[i];
        s.proof = new bytes32[](1);
        s.proof[0] = this.obsLeaf(p, DAY, w, o[1 - i]);
    }

    // --- posting -----------------------------------------------------------------------------------------------------

    function test_aDayIsPostedOnceInOrderAfterItEnds() public {
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.DayNotOver.selector, DAY));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);

        vm.warp(DAY_START + 1 days + 1);
        _post(roots, DAY, 10);
        assertEq(uint256(proofs.dayOf(DAY).watchers), 2, "two watchers");
        assertEq(uint256(proofs.dayOf(DAY).total), 10, "total");

        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.DayPostedAlready.selector, DAY));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);

        // Nor a day before the last.
        vm.warp(DAY_START + 3 days);
        RelayProofs.SignedRoot[] memory later = _roots(_keys(2, 3), DAY + 1);
        _post(later, DAY + 1, 0);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.DayPostedAlready.selector, DAY));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);
    }

    function test_aDayTooOldIsNotPosted() public {
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        vm.warp(DAY_START + 8 days + 1);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.DayTooOld.selector, DAY));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);
        vm.warp(DAY_START + 8 days - 1);
        _post(roots, DAY, 0);
    }

    function test_onlyTheKeeperPosts() public {
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        vm.warp(DAY_START + 1 days + 1);
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotKeeper.selector, STRANGER));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotKeeper.selector, OWNER));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);
    }

    function test_onlyWatchersRootsGetIn() public {
        vm.warp(DAY_START + 1 days + 1);
        // Key 9 is nobody's watcher.
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 9), DAY);
        address nine = vm.addr(9);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotWatcher.selector, nine, DAY));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);
    }

    function test_aRootSignedByAnotherKeyOrChangedIsRefused() public {
        vm.warp(DAY_START + 1 days + 1);
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        // The keeper puts another root under a watcher's signature.
        roots[0].root = keccak256("what the keeper wished it saw");
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.BadSignature.selector, roots[0].watcher));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);

        // Or signs for a watcher with its own key.
        roots = _roots(_keys(2, 3), DAY);
        RelayProofs.SignedRoot memory forged = _signed(proofs, 9, DAY, roots[1].root, 2);
        roots[1].sig = forged.sig;
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.BadSignature.selector, roots[1].watcher));
        proofs.postDay(DAY, roots, bytes32(0), 0, 0);

        // Or takes yesterday's signed root for today.
        RelayProofs.SignedRoot[] memory before = _roots(_keys(2, 3), DAY - 1);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.BadSignature.selector, before[0].watcher));
        proofs.postDay(DAY, before, bytes32(0), 0, 0);
    }

    function test_aWatcherCountsOnce() public {
        vm.warp(DAY_START + 1 days + 1);
        RelayProofs.SignedRoot[] memory one = _roots(_keys(2, 3), DAY);
        RelayProofs.SignedRoot[] memory twice = new RelayProofs.SignedRoot[](2);
        twice[0] = one[0];
        twice[1] = one[0];
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.WatchersOutOfOrder.selector, one[0].watcher));
        proofs.postDay(DAY, twice, bytes32(0), 0, 10);
        (one[0], one[1]) = (one[1], one[0]);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.WatchersOutOfOrder.selector, one[1].watcher));
        proofs.postDay(DAY, one, bytes32(0), 0, 10);
    }

    function test_aDayThatPaysHasAQuorumOfWatchers() public {
        vm.warp(DAY_START + 1 days + 1);
        uint256[] memory k = new uint256[](1);
        k[0] = 2;
        RelayProofs.SignedRoot[] memory one = _roots(k, DAY);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.BelowQuorum.selector, 1, 2));
        proofs.postDay(DAY, one, bytes32(0), 1, 5);
        // A day that paid nothing may have fewer.
        _post(one, DAY, 0);
    }

    // --- checking ----------------------------------------------------------------------------------------------------

    function test_evidenceMustProveAndCountsOnlyUp() public {
        vm.warp(DAY_START + 1 days + 1);
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        _post(roots, DAY, 0);
        RelayProofs.Observation[] memory o = _twoObs();
        RelayProofs.Seen[] memory ev = new RelayProofs.Seen[](2);
        ev[0] = _seen(proofs, roots[0].watcher, roots[0].root, roots[1].watcher, roots[1].root, o, 0);
        ev[1] = _seen(proofs, roots[1].watcher, roots[1].root, roots[0].watcher, roots[0].root, o, 0);
        assertEq(proofs.seenCount(DAY, AA, ev), 2, "both");

        // The same watcher twice is refused.
        ev[1] = ev[0];
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.WatchersOutOfOrder.selector, ev[0].watcher));
        proofs.seenCount(DAY, AA, ev);

        // An observation made up (more answers) doesn't prove.
        ev[1] = _seen(proofs, roots[1].watcher, roots[1].root, roots[0].watcher, roots[0].root, o, 1);
        ev[1].observation.up = 144;
        vm.expectRevert(bytes("another relay"));
        proofs.seenCount(DAY, AA, ev);
        ev[1].observation.relay = AA;
        vm.expectRevert(bytes("not proved"));
        proofs.seenCount(DAY, AA, ev);

        // A day not posted proves nothing.
        assertTrue(!proofs.verifyObservation(DAY + 1, ev[0].watcher, ev[0].root, 2, ev[0].rootProof, ev[0].observation, ev[0].proof), "no day");
    }

    function test_sawUpIsNinetyPercentOfHalfADay() public view {
        assertTrue(proofs.sawUp(_obs(AA, 72, 65)), "65 of 72");
        assertTrue(!proofs.sawUp(_obs(AA, 72, 64)), "64 of 72");
        assertTrue(!proofs.sawUp(_obs(AA, 71, 71)), "too few looks");
        assertTrue(proofs.sawUp(_obs(AA, 144, 130)), "130 of 144");
        assertTrue(!proofs.sawUp(_obs(AA, 144, 129)), "129 of 144");
        assertTrue(!proofs.sawUp(_obs(AA, 100, 200)), "more up than looks");
    }

    function test_rootOfMatchesOpenZeppelinsProofs() public view {
        for (uint256 n = 1; n <= 9; n++) {
            bytes32[] memory leaves = new bytes32[](n);
            for (uint256 i = 0; i < n; i++) {
                leaves[i] = keccak256(abi.encode(n, i));
            }
            bytes32 root = proofs.rootOf(_copy(leaves));
            for (uint256 i = 0; i < n; i++) {
                assertTrue(MerkleProof.verify(_proof(leaves, i), root, leaves[i]), "every leaf proves");
            }
        }
        assertEq(proofs.rootOf(new bytes32[](0)), bytes32(0), "none: zero");
    }

    function _copy(bytes32[] memory a) internal pure returns (bytes32[] memory b) {
        b = new bytes32[](a.length);
        for (uint256 i = 0; i < a.length; i++) {
            b[i] = a[i];
        }
    }

    /// The relay's proof (lib/relay_proofs.dart ProofWords.proof), written again here.
    function _proof(bytes32[] memory leaves, uint256 index) internal pure returns (bytes32[] memory out) {
        bytes32[] memory tmp = new bytes32[](16);
        uint256 k = 0;
        bytes32[] memory level = _copy(leaves);
        uint256 n = level.length;
        uint256 i = index;
        while (n > 1) {
            if ((i ^ 1) < n) tmp[k++] = level[i ^ 1];
            uint256 m = 0;
            for (uint256 j = 0; j < n; j += 2) {
                level[m++] = j + 1 < n ? Hashes.commutativeKeccak256(level[j], level[j + 1]) : level[j];
            }
            n = m;
            i >>= 1;
        }
        out = new bytes32[](k);
        for (uint256 j = 0; j < k; j++) {
            out[j] = tmp[j];
        }
    }

    // --- the owner ---------------------------------------------------------------------------------------------------

    function test_aNewWatcherWaitsAWeek() public {
        address w = vm.addr(9);
        vm.prank(OWNER);
        proofs.proposeWatcher(w);
        uint32 today = uint32(block.timestamp / 1 days);
        assertTrue(!proofs.activeOn(w, today), "not today");
        assertTrue(!proofs.activeOn(w, today + 7), "not in seven days");
        assertTrue(proofs.activeOn(w, today + 8), "from the eighth");

        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, STRANGER));
        proofs.proposeWatcher(STRANGER);

        // Named again while it is one, it would be left out for a week: refused.
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NamedBefore.selector, w2));
        proofs.proposeWatcher(w2);
        // Nor named again while it waits.
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NamedBefore.selector, w));
        proofs.proposeWatcher(w);
    }

    function test_aWatchersDaysAreNeverRewritten() public {
        vm.warp(DAY_START + 1 days + 1);
        _post(_roots(_keys(2, 3), DAY), DAY, 0);
        vm.prank(OWNER);
        proofs.removeWatcher(w3);
        assertTrue(proofs.activeOn(w3, DAY), "a watcher on the day posted");

        // Named again, it would lose the day it was one: refused, for ever.
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NamedBefore.selector, w3));
        proofs.proposeWatcher(w3);

        // Removed again later, its end would move: refused.
        vm.warp(DAY_START + 3 days);
        uint256[] memory two = new uint256[](1);
        two[0] = 2;
        _post(_roots(two, DAY + 1), DAY + 1, 0);
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotNamed.selector, w3));
        proofs.removeWatcher(w3);
        assertTrue(proofs.activeOn(w3, DAY), "still a watcher on the day posted");
        assertTrue(!proofs.activeOn(w3, DAY + 1), "and on no day after");

        // Nor can an address never named be removed (and so kept from ever being named).
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotNamed.selector, STRANGER));
        proofs.removeWatcher(STRANGER);

        // The first watchers are each named once too.
        address[] memory twice = new address[](2);
        twice[0] = w2;
        twice[1] = w2;
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NamedBefore.selector, w2));
        new RelayProofs(OWNER, KEEPER, 2, twice);
    }

    function test_payoutsTotalAndRootAgree() public {
        vm.warp(DAY_START + 1 days + 1);
        RelayProofs.SignedRoot[] memory roots = _roots(_keys(2, 3), DAY);
        vm.startPrank(KEEPER);
        // No rows, but something paid, or a root.
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.PayoutsDontAgree.selector, 0, 5, bytes32(0)));
        proofs.postDay(DAY, roots, bytes32(0), 0, 5);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.PayoutsDontAgree.selector, 0, 0, keccak256("x")));
        proofs.postDay(DAY, roots, keccak256("x"), 0, 0);
        // Rows, but no root.
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.PayoutsDontAgree.selector, 3, 5, bytes32(0)));
        proofs.postDay(DAY, roots, bytes32(0), 3, 5);
        // Rows that paid nothing are fine; so is a day of no rows at all.
        proofs.postDay(DAY, roots, keccak256("rows"), 3, 0);
        vm.stopPrank();
    }

    function test_aRemovedWatcherCountsForNoDayNotPosted() public {
        vm.warp(DAY_START + 1 days + 1);
        _post(_roots(_keys(2, 3), DAY), DAY, 0);
        // Key 3 is found taken; its root for the next day, signed already, is void.
        RelayProofs.SignedRoot[] memory next = _roots(_keys(2, 3), DAY + 1);
        vm.prank(OWNER);
        proofs.removeWatcher(w3);
        assertTrue(proofs.activeOn(w3, DAY), "still for the day posted");
        assertTrue(!proofs.activeOn(w3, DAY + 1), "not for the next");
        vm.warp(DAY_START + 2 days + 1);
        vm.prank(KEEPER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotWatcher.selector, w3, DAY + 1));
        proofs.postDay(DAY + 1, next, bytes32(0), 0, 0);
    }

    function test_aNewKeeperWaitsAWeekAndTheOldIsDroppedAtOnce() public {
        vm.prank(OWNER);
        proofs.proposeKeeper(STRANGER);
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotReady.selector, block.timestamp + 7 days));
        proofs.acceptKeeper();
        vm.warp(block.timestamp + 7 days);
        vm.prank(OWNER);
        proofs.acceptKeeper();
        assertEq(proofs.keeper(), STRANGER, "the new keeper");

        vm.prank(OWNER);
        proofs.dropKeeper();
        assertEq(proofs.keeper(), address(0), "none");
        vm.prank(address(0));
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotKeeper.selector, address(0)));
        proofs.postDay(DAY, new RelayProofs.SignedRoot[](0), bytes32(0), 0, 0);
    }

    function test_aLowerQuorumWaitsAHigherOneIsAtOnce() public {
        vm.prank(OWNER);
        proofs.setQuorum(5);
        assertEq(uint256(proofs.quorum()), 5, "higher at once");
        vm.prank(OWNER);
        proofs.setQuorum(3);
        assertEq(uint256(proofs.quorum()), 5, "lower waits");
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.NotReady.selector, block.timestamp + 7 days));
        proofs.acceptQuorum();
        vm.warp(block.timestamp + 7 days);
        vm.prank(OWNER);
        proofs.acceptQuorum();
        assertEq(uint256(proofs.quorum()), 3, "lower after a week");
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(RelayProofs.QuorumTooLow.selector, 1));
        proofs.setQuorum(1);
    }

    function test_theOwnerIsNeverGivenUp() public {
        vm.prank(OWNER);
        vm.expectRevert(RelayProofs.OwnerRequired.selector);
        proofs.renounceOwnership();
    }

    function test_gasForTwentyWatchers() public {
        uint256[] memory k = new uint256[](20);
        for (uint256 i = 0; i < 20; i++) {
            k[i] = 100 + i;
        }
        address[] memory ws = new address[](20);
        for (uint256 i = 0; i < 20; i++) {
            ws[i] = vm.addr(k[i]);
        }
        proofs = new RelayProofs(OWNER, KEEPER, 2, ws);
        RelayProofs.SignedRoot[] memory roots = _roots(k, DAY);
        vm.warp(DAY_START + 1 days + 1);
        uint256 before = gasleft();
        _post(roots, DAY, 100);
        uint256 used = before - gasleft();
        // The relay gives a post 120,000 and 30,000 a watcher (ProofKeeper.gasFor): 720,000 for twenty.
        assertTrue(used < 720_000, "within what the relay gives it");
    }
}
