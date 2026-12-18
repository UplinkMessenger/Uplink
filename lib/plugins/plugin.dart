/// App-side adapters. The Flutter SDK has no SMS service or access to contacts.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../sms.dart';

export 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' hide LucideIcon;

abstract final class SmsFacts {
  /// Whether this device can read the phone's contacts, which is how [MessageFacts.contact] is worked out for its conversations and
  /// messages ([MessageFacts.contactByName]): on a phone, Android's Contacts permission as the app last read it ([heardStatus]); on
  /// a computer, which can't ask the phone, once a conversation from it has a name at all. Without it no number has a
  /// name and everyone reads as not a contact, so a plugin from another developer sees nothing (lib/plugins/pack/
  /// format.dart packSees). The registry's switches carry it, so everything is classified again when it changes.
  static bool get contactsReadable => _contactsReadable ?? !Sms.remote;
  static set contactsReadable(bool readable) => _contactsReadable = readable;
  static bool? _contactsReadable;

  /// Back to as the app starts: a test's own setting forgotten.
  @visibleForTesting
  static void forgetContactsReadable() => _contactsReadable = null;

  /// The phone's permissions as just read: on a phone, whether it may read its contacts. A computer's own answer says
  /// nothing of its phone's, and is left out.
  static void heardStatus(SmsStatus status) {
    if (!Sms.remote) contactsReadable = status.contacts;
  }

  /// A conversation as the list holds it: its people and its last words.
  static MessageFacts conversation(Conversation c) => MessageFacts(
        thread: c.id,
        senders: [for (final p in c.people) p.address],
        // What they last sent, where your own words are newer: a pitch answered "STOP" is still a pitch (Matt,
        // 2026-11-14: "Health insurance sales people are not getting caught by the sales filter").
        text: c.heard ?? c.snippet,
        contact: c.people.any(_known),
        group: c.group,
        date: c.date,
        unread: c.unread,
        muted: c.muted,
        // Whose words these are: heard is set only for a conversation with one person not in the contacts where
        // something came in (Store.kt fills it with the newest words that came in), so where it is set the words are
        // theirs. Elsewhere the row's words may be the person's own, and that isn't known.
        outgoing: c.heard != null ? false : null,
        encrypted: c.encrypted,
        contactByName: true,
      );

  /// One message of the conversation [thread], whose other people are [people].
  static MessageFacts message(Message m, {required int thread, required List<Person> people}) {
    final from = m.outgoing ? const <Person>[] : [for (final p in people) if (p.address == m.address) p];
    final sender = from.isNotEmpty ? from : (people.length == 1 ? people : const <Person>[]);
    return MessageFacts(
      thread: thread,
      senders: m.outgoing || m.address.isEmpty ? [for (final p in people) p.address] : [m.address],
      text: m.body,
      contact: sender.any(_known),
      group: people.length > 1,
      date: m.date,
      outgoing: m.outgoing,
      id: m.key,
      network: 'sms',
      encrypted: m.encrypted,
      contactByName: true,
    );
  }

  static bool _known(Person p) => p.name != null && p.name!.isNotEmpty;
}
