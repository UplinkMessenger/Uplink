// Which automod rules a space obeys as its roles change, and messages held until a moderator approves them.
// Tests lib/voice/space_moderation.dart without any screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_moderation.dart';

void main() {
  group('SpaceModeration', () {
    test('reconciles waiting and demoted automod rules when roster changes', () async {
      final owner = NetKeys.generate();
      final admin = NetKeys.generate();
      final ownerSigner = KeysSigner(owner);
      final adminSigner = KeysSigner(admin);
      final parts = <String, String>{};
      final mod = SpaceModeration(
        room: 'room-am',
        readPart: (p) => parts[p],
        writePart: (p, v) => parts[p] = v,
      );

      final baseRoster = Roster.first(NetCrypto.hex(owner.public));
      final grant = NetCrypto.hex(await ownerSigner.sign(Roster.grantMessage(baseRoster.owner, admin.id)));
      final withAdmin = await baseRoster.next(
        assigned: {admin.id: Role.admin},
        adminGrants: {admin.id: grant},
      ).signedBy(owner.id, owner.public, ownerSigner.sign);

      // Admin signs rules before this device sees the roster making them an admin.
      final strict = AutomodRules.defaults.copyWith(level: AutomodLevel.strict);
      final signedByAdmin = (await SpaceAutomod.next(
        'room-am',
        strict,
        null,
        owner: false,
        now: 1000,
        by: admin.id,
        publicKey: admin.public,
        sign: adminSigner.sign,
      ))!;

      // Under baseRoster, admin is not yet trusted: parked in waiting, not active.
      expect(mod.heardRules(signedByAdmin.toJson(), roster: baseRoster), isFalse);
      expect(mod.ownAutomod, isNull);

      // Once roster trusts admin, reconcileRoster promotes the waiting rules.
      mod.reconcileRoster(withAdmin);
      expect(mod.ownAutomod?.rules.level, AutomodLevel.strict);
      expect(parts['r'], isNotEmpty);

      // Demoting admin moves their rules to gone (no longer active) while preserving version continuity.
      final demoted = await withAdmin.next(assigned: const {}, adminGrants: const {}).signedBy(owner.id, owner.public, ownerSigner.sign);
      mod.reconcileRoster(demoted);
      expect(mod.ownAutomod, isNull);
    });

    test('holds messages, persists approvals, releases on approval, and clears heldOwn', () async {
      final owner = NetKeys.generate();
      final member = NetKeys.generate();
      final ownerSigner = KeysSigner(owner);
      final parts = <String, String>{};
      final mod = SpaceModeration(
        room: 'room-am',
        readPart: (p) => parts[p],
        writePart: (p, v) => parts[p] = v,
      );
      final rules = AutomodRules.defaults.copyWith(level: AutomodLevel.standard, hold: const ['spoiler']);
      final msg = HangoutMessage(id: 'm1', from: member.id, name: 'Bob', text: 'big spoiler here', at: 100);

      final v = mod.verdictFor(msg, exempt: false, activeRules: rules, canApprove: (by, _) => by == owner.id);
      expect(v, isNotNull);
      mod.hold(msg, v!);
      mod.markOwnHeld(msg.id);
      expect(mod.heldMessages.map((h) => h.message.id), ['m1']);
      expect(mod.heldOwn.contains('m1'), isTrue);

      final approval = await AutomodApproval.sign('room-am', msg.id, 0, automodTextOf(msg), owner.id, owner.public, ownerSigner.sign);
      final result = mod.takeApproval(
        approval,
        existing: msg,
        canApprove: (by, _) => by == owner.id,
        verdictOf: (m) => mod.verdictFor(m, exempt: false, activeRules: rules, canApprove: (by, _) => by == owner.id),
      );
      expect(result.releaseHeld, isTrue);
      expect(result.ownCleared, isTrue);
      expect(mod.heldOwn.contains('m1'), isFalse);
      expect(mod.approvalSyncBatches(), hasLength(1));

      // Session mute helpers stay encapsulated.
      mod.setHeldMute(member.id, true);
      expect(mod.heldMutes, contains(member.id));
      mod.clearHeldMute(member.id);
      expect(mod.heldMutes, isEmpty);
    });
  });
}
