import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_lock/app_lock.dart';
import '../../art/app_icon.dart';
import '../../chat/hidden_chats.dart';
import '../../desktop/notices.dart';
import '../../inbox/inbox.dart';
import '../../inbox/merged_chats.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../account/app_lock_ui.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart';
import 'notes_screen.dart';

/// Keep the PIN prompt and protected pages above both panes, even on desktop.
Future<bool> _ask(BuildContext context, {required bool setup}) async {
  final chats = HiddenChats.instance;
  final pin = await chats.pin();
  if (!context.mounted || (!setup && !pin.isSet)) return false;
  final mode = pin.isSet ? PinSetMode.ask : PinSetMode.set;
  final result = await pushOn<bool>(
    Navigator.of(context, rootNavigator: true),
    context,
    (_) => PinSetScreen(lock: pin, mode: mode, forHiddenChats: true),
  );
  return result == true && pin.isSet && chats.configured && identical(chats, HiddenChats.instance);
}

Future<void> hideChats(BuildContext context, Iterable<Object> rows) async {
  final chats = HiddenChats.instance;
  final groups = <String, Set<String>>{};
  for (final row in rows) {
    if (row is Conversation) {
      groups[HiddenChats.text(row.id)] = {};
    } else if (row is InboxChat) {
      final members = row.network == MergedChats.networkId ? MergedChats.instance.membersOf(row.id) : const <MergedChatMember>[];
      groups[HiddenChats.network(row.network, row.id)] = {
        for (final m in members)
          if (m.text case final c?) HiddenChats.text(c.id) else if (m.network case final n?) HiddenChats.network(n.id, m.chatId),
      };
    }
  }
  if (groups.isEmpty) return;
  try {
    if (!chats.configured && !await _ask(context, setup: true)) return;
    if (!context.mounted) return;
    await chats.hide(groups);
    final desktop = DeskNotices.instance;
    if (desktop != null) {
      for (final key in {...groups.keys, for (final group in groups.values) ...group}) {
        if (key.startsWith('t:')) desktop.read(int.parse(key.substring(2)));
        if (key.startsWith('n:')) desktop.dismiss('inbox:${key.substring(2)}');
      }
    }
    if (context.mounted) toast(context, 'Hidden on this device'.t);
  } catch (_) {
    if (context.mounted) toast(context, 'Could not hide chats on this device'.t);
  }
}

Future<void> openHiddenChats(BuildContext context) async {
  final chats = HiddenChats.instance;
  if (chats.unavailable) {
    toast(context, 'Could not open hidden chats'.t);
    return;
  }
  if (!chats.configured) {
    toast(context, 'No hidden chats'.t);
    return;
  }
  try {
    if (!await _ask(context, setup: false) || !context.mounted) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    await pushOn<void>(Navigator.of(context, rootNavigator: true), context, (_) => const _Session());
  } catch (_) {
    if (context.mounted) toast(context, 'Could not open hidden chats'.t);
  }
}

/// A direct link, contact action, or already-open detail pane cannot be
/// unlocked by a PIN entered somewhere else. Access belongs to this route.
class HiddenChatGuard extends StatelessWidget {
  const HiddenChatGuard({super.key, required this.chat, required this.builder});
  final String chat;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final hidden = HiddenChats.instance;
    return ListenableBuilder(
      listenable: hidden,
      builder: (context, _) {
        if (!hidden.contains(chat) || context.dependOnInheritedWidgetOfExactType<_PrivateArea>() != null) {
          return builder(context);
        }
        return GhostPage(
          title: 'Hidden chats'.t,
          body: Center(
            child: _Action(label: 'Unlock hidden chats'.t, icon: Lucide.lock, onPress: () => openHiddenChats(context)),
          ),
        );
      },
    );
  }
}

class _PrivateArea extends InheritedWidget {
  const _PrivateArea({required super.child});

  @override
  bool updateShouldNotify(_PrivateArea oldWidget) => false;
}

/// A private navigator owns all child routes (including message details).
/// Discard it as one unit on backgrounding or when the device locks.
class _Session extends StatefulWidget {
  const _Session();
  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  bool _closed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLock.instance.addListener(_device);
  }

  void _device() {
    if (AppLock.instance.locked) _close();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _close();
  }

  void _close() {
    if (!mounted || _closed) return;
    setState(() => _closed = true);
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) Navigator.of(context).removeRoute(route);
  }

  @override
  void dispose() {
    AppLock.instance.removeListener(_device);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    return _PrivateArea(
      child: NavigatorPopHandler<void>(
        onPopWithResult: (_) => _navigator.currentState?.maybePop(),
        child: Navigator(
          key: _navigator,
          onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => _HiddenList(onClose: _close)),
        ),
      ),
    );
  }
}

typedef _Entry = ({String key, String label, WidgetBuilder? open});

class _HiddenList extends StatefulWidget {
  const _HiddenList({required this.onClose});
  final VoidCallback onClose;
  @override
  State<_HiddenList> createState() => _HiddenListState();
}

class _HiddenListState extends State<_HiddenList> {
  late Future<List<_Entry>> _items = _read();

  Future<List<_Entry>> _read() async {
    final entries = <_Entry>[];
    for (final key in HiddenChats.instance.keys.toList()) {
      if (!mounted) break;
      _Entry? entry;
      try {
        if (key.startsWith('t:')) {
          final thread = int.parse(key.substring(2));
          final c = await Sms.instance.conversation(thread, includeHidden: true);
          if (c != null) entry = (key: key, label: c.title, open: (_) => conversationPage(thread: thread, people: c.people));
        } else {
          final i = key.indexOf(':', 2);
          final n = Inbox.instance.named(key.substring(2, i));
          final id = key.substring(i + 1);
          if (n is MergedChats) {
            for (final thread in HiddenChats.instance.textMembers(key)) {
              if (!mounted) break;
              final c = await Sms.instance.conversation(thread, includeHidden: true);
              if (c != null) n.noteTexts([c]);
            }
          }
          final chat = n is MergedChats ? n.chatOf(id) : n?.chatById(id);
          if (n != null && chat != null) {
            entry = (key: key, label: chat.title, open: (_) => InboxChatScreen(network: n, chatId: id, fallback: chat));
          }
        }
      } catch (_) {
        // A disconnected service must not hide the rest of the list.
      }
      entries.add(entry ?? (key: key, label: 'Conversation unavailable'.t, open: null));
    }
    return entries;
  }

  Future<void> _restore(String key) async {
    try {
      await HiddenChats.instance.restore(key);
      if (mounted) {
        setState(() {
          _items = _read();
        });
      }
    } catch (_) {
      if (mounted) toast(context, 'Could not restore chat'.t);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Hidden chats'.t,
      onBack: widget.onClose,
      actions: [IconTap(icon: Lucide.lock, label: 'Lock'.t, onPressed: widget.onClose)],
      body: FutureBuilder<List<_Entry>>(
        future: _items,
        builder: (context, snapshot) {
          final entries = snapshot.data;
          if (entries == null) return const SizedBox.shrink();
          if (entries.isEmpty) return Center(child: Text('No hidden chats'.t, style: pageText(t, t.fontSize('sm'))));
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: entries.length,
                itemBuilder: (context, i) {
                  final item = entries[i];
                  final open = item.open;
                  return Row(
                    children: [
                      Expanded(
                        child: _Action(
                          label: item.label,
                          icon: Lucide.messageSquare,
                          onPress: open == null ? null : () => push<void>(context, open),
                        ),
                      ),
                      _Action(label: 'Unhide'.t, icon: Lucide.eye, onPress: () => _restore(item.key)),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.label, required this.icon, required this.onPress});
  final String label;
  final LucideIcon icon;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      semanticLabel: label,
      onPressed: onPress,
      builder: (_, s) => insetRow(
        t,
        s,
        vertical: 15,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 16, color: t.color('app-ink-3')),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
