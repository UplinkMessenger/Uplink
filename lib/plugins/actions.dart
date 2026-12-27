/// Things to do with what a message says, as small buttons under it. A date or a time
/// becomes Add to calendar, with the day filled in; a street address, Open in Maps; a tracking number, Track, at its
/// carrier; a phone number written in the words, Call; a sign-in code, Copy. Everything is found on the phone, in the
/// words alone; the calendar and the map are Android's own, opened with the details for the person to save.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import '../kit/settings_type.dart';
import '../sms.dart';
import '../ui/common/common.dart';

/// One thing to do with a message.
@immutable
class MessageAction {
  const MessageAction(this.kind, this.label, this.value, {this.at, this.allDay = false});

  /// `event`, `map`, `track`, `call` or `code`.
  final String kind;

  /// What its button says: "Fri 7:00 PM", "Open in Maps".
  final String label;

  /// What it acts on: the address, the tracking link, the number, the code; the words for an event.
  final String value;
  final DateTime? at;
  final bool allDay;
}

/// Give the core the local calendar fields. Reconstruct dates in the device zone so daylight saving applies there.
int pluginWallTime(DateTime at) => DateTime.utc(at.year, at.month, at.day, at.hour, at.minute, at.second, at.millisecond).millisecondsSinceEpoch;

DateTime pluginLocalTime(int ms) {
  final at = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  return DateTime(at.year, at.month, at.day, at.hour, at.minute, at.second, at.millisecond);
}

({DateTime at, bool allDay})? whenIn(String text, DateTime now) {
  final when = core.messageOffers(text, pluginWallTime(now)).event;
  return when == null ? null : (at: pluginLocalTime(when.at), allDay: when.allDay);
}

String? addressIn(String text) => core.messageOffers(text, 0).address;
({String carrier, String url})? trackingIn(String text) => core.messageOffers(text, 0).tracking;
String? numberIn(String text) => core.messageOffers(text, 0).number;

String _clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return d.minute == 0 ? '$h ${d.hour < 12 ? 'AM' : 'PM'}' : '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

const _week = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A day as a button says it: "Today 7 PM", "Fri 7 PM", "Nov 20".
String whenLabel(DateTime at, bool allDay, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final diff = day.difference(today).inDays;
  final d = diff == 0 ? 'Today' : diff == 1 ? 'Tomorrow' : diff > 1 && diff < 7 ? _week[at.weekday - 1] : '${_mon[at.month - 1]} ${at.day}';
  return allDay ? d : '$d ${_clock(at)}';
}

/// The things to do with [text], in the order their buttons stand.
List<MessageAction> actionsIn(String text, DateTime now, {bool fromContact = true}) {
  final offers = core.messageOffers(text, pluginWallTime(now));
  MessageAction calendar() {
    final event = offers.event!;
    final at = pluginLocalTime(event.at);
    return MessageAction('event', whenLabel(at, event.allDay, now), text, at: at, allDay: event.allDay);
  }
  return [for (final button in offers.buttons) switch (button) {
    core.QuickOffer.code => MessageAction('code', 'Copy ${offers.code}', offers.code!),
    core.QuickOffer.track => MessageAction('track', 'Track ${offers.tracking!.carrier}', offers.tracking!.url),
    core.QuickOffer.event => calendar(),
    core.QuickOffer.map => MessageAction('map', 'Open in Maps', offers.address!),
    core.QuickOffer.call => MessageAction('call', 'Call ${offers.number}', offers.number!),
  }];
}

/// As much of a clock as [actionsIn] reads: the day it is, and whether a time written to the minute has gone. The
/// minute it is in, whether it stands exactly on it, and its zone say both.
typedef _Clock = (int minute, bool exactly, Duration zone);

/// What [actionsIn] found in a message's words, by the words, and the clock it was found at. Every message near the
/// screen asks at each build of its conversation, and an asking is a dozen patterns.
final _found = <String, (_Clock, List<MessageAction>)>{};
const _foundKept = 500;

/// [actionsIn], searched for once for the same words in the same minute, so a button for a time still turns over the
/// moment the time has gone. The list is kept, and not to be changed.
List<MessageAction> _actionsAt(String text, DateTime now) {
  final us = now.microsecondsSinceEpoch;
  final clock = (us ~/ Duration.microsecondsPerMinute, us % Duration.microsecondsPerMinute == 0, now.timeZoneOffset);
  final had = _found[text];
  if (had != null && had.$1 == clock) return had.$2;
  ActionsPlugin.debugScans++;
  final found = List<MessageAction>.unmodifiable(actionsIn(text, now));
  _found
    ..remove(text)
    ..[text] = (clock, found);
  // The oldest go first.
  while (_found.length > _foundKept) {
    _found.remove(_found.keys.first);
  }
  return found;
}

class ActionsPlugin extends UplinkPlugin {
  const ActionsPlugin({this.now})
      : super(
          id: 'actions',
          name: 'Quick actions',
          home: FeatureHome.messages,
          shelf: PluginShelf.messages,
          onByDefault: true,
        );

  /// The clock (a test's).
  final DateTime Function()? now;

  /// How many times a message's words have been searched for things to do ([actionsIn]) for under it (a test counts
  /// them).
  @visibleForTesting
  static int debugScans = 0;

  @override
  String get description => 'A date, an address, a tracking number or a phone number in a message gets a button: Add to calendar, Open in Maps, Track, Call.';

  @override
  LucideIcon get icon => Lucide.sparkles;

  // Its card and page on the Plugins page.
  @override
  String get tagline => 'A button under a message for a date, an address or a number in it.';

  @override
  List<String> get adds => const ['Add to calendar, for a day or a time', 'Open in Maps, for a street address', 'Track, for a tracking number', 'Call and Copy, for a phone number or a code'];

  @override
  List<PluginReach> get reaches => const [PluginReach(Lucide.messageSquare, 'The words of the message on the screen', 'Found on this phone. Nothing is sent anywhere.')];

  @override
  List<SlotFill> get slots => [
        Slots.underMessage.fill((context, place, prefs) {
          final found = _actionsAt(place.facts.text, (now ?? DateTime.now)());
          // A computer has no calendar or map of the phone's: what it can do is copy and open links.
          final here = Sms.remote ? found.where((a) => a.kind == 'code' || a.kind == 'track').toList() : found;
          return here.isEmpty ? const [] : [ActionChips(actions: here)];
        }),
      ];

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(hue: 'cyan', intro: 'Buttons under a message for what it says.', summary: (prefs) => 'Calendar, Maps, tracking, calls');

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.note(label: 'Add to calendar', hint: 'A day or a time: "Friday at 7", "tomorrow 9:30am", "Nov 20". The calendar opens with it filled in.', icon: Lucide.calendarDays),
        PluginSetting.note(label: 'Open in Maps', hint: 'A street address.', icon: LucideMore.target),
        PluginSetting.note(label: 'Track', hint: 'A UPS, USPS or FedEx tracking number: the carrier\'s page for it.', icon: LucideMore.package),
        PluginSetting.note(label: 'Call, Copy', hint: 'A phone number written in the words; a sign-in code.', icon: Lucide.phone),
        PluginSetting.note(label: 'On this phone only', hint: 'Found in the message\'s words, on the phone. Nothing is sent anywhere.', icon: Lucide.lock),
      ];
}

/// The buttons under a message.
class ActionChips extends StatelessWidget {
  const ActionChips({super.key, required this.actions});
  final List<MessageAction> actions;

  static LucideIcon _icon(String kind) => switch (kind) {
        'event' => Lucide.calendarPlus,
        'map' => LucideMore.target,
        'track' => LucideMore.package,
        'call' => Lucide.phone,
        _ => Lucide.copy,
      };

  /// A chip pressed: a code is copied; a parcel, a place, a number or a date is handed to the phone's own app for it.
  Future<void> _run(BuildContext context, MessageAction a) async {
    switch (a.kind) {
      case 'code':
        await Clipboard.setData(ClipboardData(text: a.value));
        if (context.mounted) toast(context, 'Copied ${a.value}');
      case 'track':
        await Sms.instance.openLink(a.value);
      case 'map':
        if (!await Sms.instance.openMap(a.value) && context.mounted) toast(context, 'No map app to open it');
      case 'call':
        await Sms.instance.dial(a.value);
      case 'event':
        final title = a.value.replaceAll('\n', ' ').trim();
        final ok = await Sms.instance.addEvent(title: title.length > 60 ? '${title.substring(0, 60)}…' : title, begin: a.at!, allDay: a.allDay, notes: a.value);
        if (!ok && context.mounted) toast(context, 'No calendar app to add it to');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Wrap(spacing: t.space(2), runSpacing: t.space(1), children: [
      for (final a in actions)
        GlacierPressable(
          onPressed: () => _run(context, a),
          semanticLabel: a.kind == 'event' ? 'Add to calendar, ${a.label}' : a.label,
          builder: (context, state) => Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1) + 2),
            decoration: BoxDecoration(
              color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
              borderRadius: BorderRadius.circular(t.radius('full')),
              border: Border.all(color: t.color('app-rule')),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(_icon(a.kind), size: 14, strokeWidth: 2.2, wash: false, color: t.color('app-ink-2')),
              SizedBox(width: t.space(1) + 2),
              Text(a.label, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink'))),
            ]),
          ),
        ),
    ]);
  }
}
