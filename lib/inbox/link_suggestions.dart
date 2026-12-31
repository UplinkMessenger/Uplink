import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../chat/hidden_chats.dart';
import '../sms.dart';
import 'chat_links.dart';
import 'inbox.dart';
import 'linked_account.dart';
import 'merged_chats.dart';

/// Only visible DM metadata. No history fetches, directory searches or messages
/// sent to the other accounts when considering a link.
typedef LinkPeer = ({
  String address,
  String handle,
  String service,
  String via,
  String? account,
  String title,
  Person face,
  String snippet,
  DateTime date,
});

class LinkSuggestions {
  LinkSuggestions._(this.current, this.others);
  final LinkPeer current;
  final List<LinkPeer> others;

  static Listenable get changes => Listenable.merge([
    Inbox.instance.changes, MergedChats.instance.textPeers, ChatLinks.instance, HiddenChats.instance,
  ]);

  static String? _handle(InboxNetwork network, InboxChat chat) {
    if (chat.group || chat.channel || chat.service || !chat.listed || chat.stranger || chat.cold || chat.flag != null) return null;
    return network is LinkedAccount ? network.peerHandle(chat.id) : network.directContact(chat)?.handle;
  }

  static LinkPeer _external(InboxNetwork network, InboxChat chat, String handle) {
    final address = ChatLinks.chat(network.id, chat.id);
    return (address: address, via: network.id, service: network.name,
      account: network is LinkedAccount ? network.portableAccountId : network.account,
      title: chat.title, handle: handle, date: chat.date, snippet: chat.snippet,
      face: Person(address: address, name: chat.title, photo: chat.avatar));
  }

  static LinkPeer? _native(Conversation? c) {
    if (c == null || c.archived || c.blocked || c.group || c.people.length != 1 || HiddenChats.instance.hidesText(c.id)) return null;
    final peer = c.people.first;
    if (!peer.address.startsWith('@')) return null;
    return (address: ChatLinks.text(peer.address), via: 'uplink', service: 'Uplink', account: null,
      title: c.title, handle: peer.address, date: c.date, snippet: c.snippet, face: peer);
  }

  static LinkPeer? _source(String address) {
    final source = core.mergedAddress(address, false);
    if (source == null) return null;
    if (source.network == null) return _native(MergedChats.instance.textOf(source.chat));
    final n = Inbox.instance.named(source.network!);
    if (n == null || n.state != InboxState.ready) return null;
    final chat = n.shownChats.where((c) => c.id == source.chat).firstOrNull;
    if (chat == null) return null;
    final handle = _handle(n, chat);
    return handle == null ? null : _external(n, chat, handle);
  }

  static LinkSuggestions? find(String address) {
    final links = ChatLinks.instance;
    if (!links.keeps || links.personOf(address) != null) return null;
    final current = _source(address);
    if (current == null || current.handle.isEmpty) return null;

    // Narrow before creating avatars or passing any candidate ids to core.
    String key(String handle) {
      final lower = handle.trim().toLowerCase();
      return lower.startsWith('@') ? lower.substring(1) : lower;
    }
    final name = key(current.handle);
    final peers = <String, LinkPeer>{};
    for (final n in Inbox.instance.ready) {
      if (n.id == current.via) continue;
      for (final chat in n.shownChats) {
        final handle = _handle(n, chat);
        if (handle == null || key(handle) != name) continue;
        final peer = _external(n, chat, handle);
        peers[peer.address] = peer;
      }
    }
    if (current.via != 'uplink') {
      for (final text in MergedChats.instance.texts) {
        if (key(text.people.first.address) != name) continue;
        final peer = _native(text);
        if (peer != null) peers[peer.address] = peer;
      }
    }
    if (peers.isEmpty) return null;
    final matches = core.chatLinkSuggestions(kept: links.kept, chat: address, handle: current.handle,
      candidates: [for (final peer in peers.values) (address: peer.address, handle: peer.handle)]);
    if (matches.isEmpty) return null;
    final others = [for (final id in matches) peers[id]!]..sort((a, b) => b.date.compareTo(a.date));
    return LinkSuggestions._(current, others);
  }

  /// Never act on a stale prompt after sign-out, a username change, hiding
  /// a chat, or the arrival of a link from another device.
  bool sameAccounts(LinkSuggestions? latest) {
    bool same(LinkPeer a, LinkPeer b) => a.address == b.address && a.account == b.account && a.handle == b.handle;
    return latest != null && same(current, latest.current) && others.length == latest.others.length &&
      others.every((peer) => latest.others.any((other) => same(peer, other)));
  }
}
