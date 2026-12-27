import 'dart:async';
import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/foundation.dart';

import '../account/account.dart';
import '../net/net.dart';
import '../sms.dart';
import '../standalone/friend_directory.dart';
import '../standalone/standalone.dart';
import 'link/link.dart' show PhoneLink;
import 'remote.dart';

/// A computer of its own with a phone linked for its texts.
///
/// Everything the computer is stays its own ([own]): who it is, its Uplink account, friends by username and the
/// conversations with them, circles, its choices. Linking a phone takes none of that over, and moves nothing: it only
/// lays the phone's texts beside the computer's own conversations, asked across the link ([link]). Being the same
/// person on both is the account's to do (both signed in to one Uplink account), not the link's.
///
/// What is asked goes to one side or the other:
/// - a conversation or message kept here, or an `@` address (a friend by username, Notes to self): [own];
/// - a phone conversation (one [own] does not keep), a phone number, or a call only the phone answers: [link];
/// - the lists (conversations, the archived count, search, where encryption stands): both, together.
///
/// Before this, linking a phone made the computer the phone's (lib/desktop/own_calls.dart, which a computer linked that
/// way keeps).
class DeskTexts implements SmsCalls, CapableCalls, OwnNetworkCalls {
  DeskTexts(this.own, this.link);

  /// The computer's own: everything but the texts.
  final StandaloneCalls own;

  /// The link to the phone (LinkCalls): its texts, and what only it does.
  final SmsCalls link;

  /// What the phone does for a computer: its texts, pictures, stickers and the like ([Sms.can]).
  @override
  Set<String> get caps => link is CapableCalls ? (link as CapableCalls).caps : const {};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final a = arguments is Map ? arguments : const {};
    return (await _answer(method, a, arguments)) as T?;
  }

  Future<Object?> _phone(String method, Object? arguments) => link.invokeMethod<Object?>(method, arguments);

  /// The phone's answer, or [fallback] where it can't be reached or refuses: a list goes on without its texts.
  Future<Object?> _phoneOr(String method, Object? arguments, Object? fallback) async {
    try {
      return await _phone(method, arguments) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  Future<Object?> _answer(String method, Map a, Object? arguments) async {
    final plan = core.pairDeskPlan(method);
    if (plan == null) {
      // Send only the routing fields. In particular an attachment or a secret
      // stays in the device call, and is never serialized to make this choice.
      final route = await own.chats.seat.running.pairRoute(method, jsonEncode({
        for (final key in const ['thread', 'address', 'addresses'])
          if (a.containsKey(key)) key: a[key],
      }));
      return route == 'own' ? own.invokeMethod<Object?>(method, arguments) : _phone(method, arguments);
    }

    final first = switch (plan.first) {
      core.PairDeskSource.phone => await _phoneOr(method, arguments, jsonDecode(plan.value)),
      core.PairDeskSource.own => await own.invokeMethod<Object?>(method, arguments),
      core.PairDeskSource.skip => null,
    };
    switch (plan.finish) {
      case core.PairDeskFinish.append:
      case core.PairDeskFinish.appendPeers:
        final rows = first as List?;
        final phone = plan.finish == core.PairDeskFinish.appendPeers ? FriendDirectory.phoneRecords(rows) : rows;
        return [...?phone, ...?(await own.invokeMethod<List>(method, arguments))];
      case core.PairDeskFinish.page:
        final page = Map<String, Object?>.from(first as Map);
        if (core.pairOwnPage((a['offset'] as num?)?.toInt())) {
          page['items'] = [...((page['items'] as List?) ?? const []), for (final chat in await own.chats.sorted(archived: a['archived'] == true)) own.chats.conversation(chat)];
        }
        return page;
      case core.PairDeskFinish.count:
        return (first as num).toInt() + (((await own.invokeMethod(method, arguments)) as num?)?.toInt() ?? 0);
      case core.PairDeskFinish.divide:
        final ids = [for (final id in (a['threads'] as List? ?? const [])) (id as num).toInt()];
        final local = ids.where(own.chats.ownsThread).toList();
        for (final group in core.pairDeleteGroups(ids, local)) {
          await (group.own ? own : link).invokeMethod(method, {...a, 'threads': group.threads});
        }
        return null;
      case core.PairDeskFinish.alsoPhone:
        unawaited(_phoneOr(method, arguments, null));
        return null;
      case core.PairDeskFinish.status:
        final mine = Map<String, Object?>.from((first as Map?) ?? const {});
        return {...mine, ...(jsonDecode(plan.value) as Map<String, dynamic>)};
      case core.PairDeskFinish.answer:
        return jsonDecode(plan.value);
    }
  }
}

/// Which Uplink account the linked phone is on, as it last said, beside this computer's own (Settings › Your phone):
/// one account on both is what keeps chats, friends and circles the same on each. Asked of the phone read-only each
/// time the link comes up: a handover of its friends' list alone, with none of
/// this computer's sent, changes nothing on the phone (lib/friends/handover.dart).
class DeskPhoneAccount {
  DeskPhoneAccount._();

  /// The phone's username and account address (empty where it is in none), and whether it is this computer's account
  /// too; null until the phone has said, or where it is from before it could.
  static final state = ValueNotifier<({String username, String address, bool same})?>(null);

  /// Asks the phone whenever [link] comes up.
  static void watch(PhoneLink link, LinkCalls calls) {
    var busy = false;
    Future<void> ask() async {
      if (!core.pairAccountDue(busy: busy, online: link.online, caps: calls.caps.toList())) return;
      busy = true;
      try {
        final r = await calls.invokeMethod<Map>('handover', const {'only': 'buddies'});
        state.value = core.pairAccountView(
          reply: jsonEncode({'me': r?['me'], 'account': r?['account']}), ownId: Net.instance.id, ownAddress: Account.instance.address,
        );
      } catch (_) {
        // Asked again as the link comes back.
      } finally {
        busy = false;
      }
    }

    link.addListener(() => unawaited(ask()));
    unawaited(ask());
  }
}
