import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// A card in a space's message, put there by an app built on Uplink with the SDK: a trade, an order, a match, a
/// listing. A title, a few words, facts in a row, the link it opens and up to three buttons, and the app's own data, which
/// only that app reads. The core reads them, as the SDK does (native/core/src/spaces/cards.rs).
@immutable
class MessageCard {
  const MessageCard(this.kind, {this.title = '', this.description = '', this.link, this.color, this.fields = const [], this.actions = const [], this.footer = '', this.data});

  MessageCard.of(core.RoomCard it)
    : this(
        it.kind,
        title: it.title,
        description: it.words,
        link: it.link,
        color: it.color,
        fields: it.facts,
        actions: it.buttons,
        footer: it.footer,
        data: it.data == null ? null : jsonDecode(it.data!) as Map<String, Object?>,
      );

  /// The app's word for what it is: `trade`.
  final String kind;
  final String title;
  final String description;

  /// What pressing it opens: `https://` only.
  final String? link;

  /// Its accent, `#rrggbb` in small letters.
  final String? color;
  final List<({String name, String value})> fields;
  final List<({String label, String? link, String? id})> actions;
  final String footer;

  /// The app's own data, as it came.
  final Map<String, Object?>? data;

  /// What it is called in a line: its title, or its kind.
  String get head => title.isEmpty ? kind : title;

  /// Its line for a reader that knows no cards: that, and its link.
  String get line => link == null ? head : '$head · $link';

  /// Its host, as drawn over its title: `trade.example`; null where it has no link.
  String? get host {
    final l = link;
    if (l == null) return null;
    final h = Uri.tryParse(l)?.host ?? '';
    return h.isEmpty ? null : (h.startsWith('www.') ? h.substring(4) : h);
  }

  /// The buttons a press can do something with here: those with a link.
  List<({String label, String link})> get openable => [
        for (final a in actions)
          if (a.link != null) (label: a.label, link: a.link!),
      ];

  /// Its accent as a colour, where it has one.
  int? get argb => color == null ? null : 0xFF000000 | int.parse(color!.substring(1), radix: 16);
}
