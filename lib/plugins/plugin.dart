/// App-side adapters. The Flutter SDK has no SMS service or access to contacts.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../sms.dart';

export 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart' hide LucideIcon;

abstract final class SmsFacts {
  /// Whether this device can read the phone's contacts, which is how [MessageFacts.contact] is worked out for its conversations and
  /// messages ([MessageFacts.contactByName]): on a phone, Android's Contacts permission as the app last read it ([heardStatus]); on
  /// a computer, which can't ask the phone, once a conversation from it has a name at all. Without it no number has a
  /// name and everyone reads as not a contact, so a plugin from another developer sees nothing (lib/plugins/pack/
  /// format.dart packSees). The registry's switches carry it, so everything is classified again when it changes.
  static bool get contactsReadable => _contacts().readable;
  static set contactsReadable(bool readable) {
    _contactsReadable = readable;
    _cached = null;
  }

  static bool? _contactsReadable;
  static (bool, core.PluginContacts)? _cached;

  // Read frequently by classifiers. Keep the answer until a new status arrives,
  // a linked phone supplies evidence, or the active transport changes.
  static core.PluginContacts _contacts({bool? permission, List<int> lengths = const []}) {
    final remote = Sms.remote;
    final current = _cached;
    if (current != null && current.$1 == remote && permission == null && lengths.isEmpty) return current.$2;
    final next = core.pluginContacts(remote: remote, previous: _contactsReadable, permission: permission, lengths: lengths);
    _contactsReadable = next.recorded;
    _cached = (remote, next);
    return next;
  }

  /// Back to as the app starts: a test's own setting forgotten.
  @visibleForTesting
  static void forgetContactsReadable() {
    _contactsReadable = null;
    _cached = null;
  }

  static void heardStatus(SmsStatus status) {
    _contacts(permission: status.contacts);
  }

  static void heardContacts(Iterable<Conversation> fresh) {
    if (!_contacts().inspect) return;
    _contacts(lengths: [
      for (final chat in fresh)
        for (final person in chat.people)
          if (person.name case final name?) name.length,
    ]);
  }

  static List<core.PluginPerson> _people(List<Person> people) => [
    for (final person in people) (address: person.address, name: person.name, group: person.gmGroup),
  ];

  static MessageFacts conversation(Conversation c) => conversations([c]).single;

  /// Ask once for all headers before the first screen is drawn. Keep the
  /// preview strings and SDK objects here, including the actual sender order.
  static List<MessageFacts> conversations(Iterable<Conversation> fresh) {
    final rows = fresh is List<Conversation> ? fresh : fresh.toList(growable: false);
    final headers = core.registryHeaders([
      for (final c in rows) (people: _people(c.people), grouped: c.groupId != null, heard: c.heard != null),
    ]);
    return List.generate(rows.length, (i) {
      final c = rows[i], header = headers[i];
      return MessageFacts(
        thread: c.id,
        senders: [for (final p in c.people) p.address],
        text: header.useHeard ? c.heard! : c.snippet,
        contact: header.contact,
        group: header.group,
        date: c.date,
        unread: c.unread,
        muted: c.muted,
        outgoing: header.outgoing,
        encrypted: c.encrypted,
        contactByName: true,
      );
    }, growable: false);
  }

  /// One message of the conversation [thread], whose other people are [people].
  static MessageFacts message(Message m, {required int thread, required List<Person> people}) {
    final sender = core.registrySender(people: _people(people), address: m.address, outgoing: m.outgoing);
    return MessageFacts(
      thread: thread,
      senders: sender.senders,
      text: m.body,
      contact: sender.contact,
      group: sender.group,
      date: m.date,
      outgoing: m.outgoing,
      id: m.key,
      network: 'sms',
      encrypted: m.encrypted,
      contactByName: true,
    );
  }
}
