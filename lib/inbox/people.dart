/// People, put together from the phone's contacts and the networks', one row a person (native/core/src/search/people.rs).
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'inbox.dart';

/// One way to write to someone.
@immutable
class Reach {
  const Reach.phone(String this.address) : contact = null;
  const Reach.on(InboxContact this.contact) : address = null;

  /// A text (or Uplink, for a friend) to this number.
  final String? address;

  /// A chat on this contact's network.
  final InboxContact? contact;

  /// 'phone', or the network's id ('telegram', 'signal').
  String get kind => contact?.network ?? 'phone';
}

/// Someone in the contacts, however many ways they can be reached.
@immutable
class Someone {
  const Someone({required this.name, required this.reaches, this.photo, this.number, this.label, this.friend = false, this.inPhone = false});

  final String name;
  final String? photo;

  /// The number shown under the name, where there is one.
  final String? number;

  /// The phone contact's label for the number (Mobile, Work).
  final String? label;

  /// On Uplink (lib/friends/friends.dart): a text to them goes over the internet.
  final bool friend;

  /// In the phone's own contacts.
  final bool inPhone;

  /// Every way to write to them: the phone first, then each network.
  final List<Reach> reaches;

  /// The networks they are on, by id.
  Set<String> get kinds => {for (final r in reaches) r.kind};
}

/// A phone contact, as the phone gives it (Sms.searchContacts), and whether they are a friend.
@immutable
class PhoneContact {
  const PhoneContact({required this.address, this.name, this.photo, this.label, this.friend = false});
  final String address;
  final String? name;
  final String? photo;
  final String? label;
  final bool friend;
}

/// What two ways of writing the same number agree on. Empty for what is no number.
String numberKey(String? number) => core.searchNumber(number ?? '');

/// The people of the [phone]'s contacts and the networks' [contacts], once each: friends on Uplink first, by name, then those
/// of the phone in its order and the rest by name. [friends] are those by username, added where nobody listed has theirs.
///
/// Narrowed to [whom], which is `all`, `phone`, `friends` or a network's id, and to whoever answers what was [typed], as the
/// numbers in [onPhone] do, which the phone itself found for it.
List<Someone> gather(
  List<PhoneContact> phone,
  List<InboxContact> contacts, {
  List<PhoneContact> friends = const [],
  String whom = 'all',
  String typed = '',
  List<String> onPhone = const [],
}) {
  core.SearchPhoned phoned(PhoneContact c) => (address: c.address, name: c.name, photo: c.photo, label: c.label, isFriend: c.friend);
  final found = core.searchPeople(
    phone: [for (final c in phone) phoned(c)],
    contacts: [for (final c in contacts) (network: c.network, id: c.id, name: c.name, number: c.number, handle: c.handle, photo: c.avatar)],
    friends: [for (final c in friends) phoned(c)],
    whom: whom,
    typed: typed,
    onPhone: onPhone,
  );
  return [
    for (final it in found)
      Someone(
        name: it.name,
        photo: it.photo,
        number: it.number,
        label: it.label,
        friend: it.isFriend,
        inPhone: it.isPhoned,
        reaches: [if (it.isTexted) Reach.phone(it.number!), for (final at in it.contacts) Reach.on(contacts[at])],
      ),
  ];
}
