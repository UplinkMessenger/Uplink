import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_lock/app_lock.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../kit/gradient_fill.dart';
import '../kit/settings_kit.dart';
import 'package:uplink_crypto/crypto.dart';
import '../plugins/registry.dart';
import '../ui/account/app_lock_ui.dart';
import '../ui/common/common.dart' hide clock;
import '../ui/plugins_page/market_parts.dart';
import '../ui/account/safety_number_ui.dart';
import 'device_store.dart';
import 'exchange.dart';
import 'host.dart';
import 'vault.dart';

// A direct share sends only the selected value, never the whole record.
typedef VaultChat = ({
  String destination,
  bool unencrypted,
  Future<void> Function(String) send,
});

Future<void> openVault(
  BuildContext context, {
  Buddy? friend,
  VaultCard? card,
  VaultChat? chat,
}) async {
  if (chat != null && (friend != null || card != null)) return;
  final app = AppState.of(context);
  final plugin = vaultPlugin(app);
  if (plugin == null) {
    toast(context, 'Add Vault from the Marketplace on this device first.');
    return;
  }
  if (friend != null && !verifiedBuddy(app, friend.id)) {
    await showFriendSafetyNumber(context, friend);
    if (!context.mounted || !verifiedBuddy(app, friend.id)) return;
  }
  final current = PluginRegistry.instance.authorize(plugin, AppStore(app));
  if (context.mounted && current()) {
    await push<void>(
      context,
      (_) =>
          VaultScreen(friend: friend, card: card, chat: chat, grant: current),
    );
  }
}

String _remaining(int until) {
  if (until == 0) return 'Until revoked';
  final seconds = (until - nowMs()) ~/ 1000;
  if (seconds <= 0) return 'Expired';
  if (seconds < 60) return '${seconds}s left';
  if (seconds < 3600) return '${(seconds / 60).ceil()} min left';
  return '${(seconds / 3600).ceil()} h left';
}

Widget? vaultMessage(
  BuildContext context,
  String text,
  Buddy? friend,
  bool outgoing,
) {
  if (friend == null || !text.startsWith('🔐 Shared login')) return null;
  final card = VaultCard.parse(text);
  if (card == null) return null;
  return Align(
    alignment: outgoing
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: _Panel(
          title: 'Shared login',
          caption:
              '${outgoing ? 'For' : 'From'} @${friend.username} · ${card.once ? 'One use · ' : ''}${_remaining(card.expires)}',
          action: outgoing ? 'Manage access' : 'Unlock in Vault',
          onTap: () => openVault(
            context,
            friend: outgoing ? null : friend,
            card: outgoing ? null : card,
          ),
        ),
      ),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.caption,
    required this.action,
    required this.onTap,
  });
  final String title, caption, action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: GradientBox(
      borderRadius: BorderRadius.circular(22),
      gradient: const LinearGradient(
        colors: [Color(0xff433697), Color(0xff261d59)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              AppIcon(Lucide.lockKeyhole, color: Color(0xff77ead5), size: 19),
              SizedBox(width: 9),
              Text(
                'UPLINK VAULT',
                style: TextStyle(
                  color: Color(0xffa5f4e4),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          Text(
            title,
            style: const TextStyle(
              color: Color(0xffffffff),
              fontSize: 21,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            caption,
            style: const TextStyle(
              fontSize: 14,
              color: Color(0xffe3ddff),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 17),
          MarketButton(
            label: action,
            onPress: onTap,
            look: MarketButtonLook.filled,
            color: const Color(0xfff4f1ff),
            onColor: const Color(0xff32226e),
          ),
        ],
      ),
    ),
  );
}

enum _Page { home, edit, folder, detail, share, confirmText, access, received }

class VaultScreen extends StatefulWidget {
  const VaultScreen({
    super.key,
    required this.grant,
    this.friend,
    this.card,
    this.chat,
  });
  final VaultChat? chat;
  final bool Function() grant;
  final Buddy? friend;
  final VaultCard? card;
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> with WidgetsBindingObserver {
  final _title = TextEditingController(),
      _user = TextEditingController(),
      _password = TextEditingController();
  final _lock = AppLock.instance;
  VaultHost? _host;
  Vault get _vault => _host!.vault;
  bool _busy = false,
      _shown = false,
      _once = false,
      _collection = false,
      _refresh = false;
  String? _error, _selected, _folder, _peer;
  DeliveryView? _remote;
  _Page _page = _Page.home;
  SecretKind _kind = SecretKind.login;
  Lifetime _life = Lifetime.day;
  Timer? _timer;
  int _epoch = 0, _last = nowMs();
  final _sinceRefresh = clock.stopwatch();
  late AppState _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppState.of(context);
  }

  @override
  void didUpdateWidget(VaultScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // An open editor and any pending authentication belong to the
    // original recipient and send callback.
    if (oldWidget.chat != widget.chat ||
        oldWidget.friend?.id != widget.friend?.id ||
        oldWidget.friend?.key != widget.friend?.key ||
        oldWidget.card != widget.card ||
        !widget.grant()) {
      _seal();
    }
  }

  @override

  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lock.addListener(_locked);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final host = _host;
      if (host == null) return;
      final remote = _remote;
      final now = nowMs();
      if (!host.active ||
          now - _last >= 60000 ||
          now < _last ||
          (widget.card != null && !host.verified(widget.friend!.id)) ||
          (remote != null && remote.expires != 0 && remote.expires <= now)) {
        _seal();
        return;
      }
      if (remote != null &&
          !remote.once &&
          _sinceRefresh.elapsed >= const Duration(seconds: 10) &&
          !_refresh) {
        unawaited(_read(host));
      }
      if (_page == _Page.access || remote != null) setState(() {});
    });
  }

  Completer<void>? _resume;

  // Touch ID and Windows Hello may complete before the window regains focus.
  // Only wait during authentication. An open vault still locks immediately.
  Future<bool> _foreground() async {
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState == AppLifecycleState.inactive) {
      final resume = _resume = Completer<void>();
      await resume.future.timeout(const Duration(seconds: 5), onTimeout: () {});
      if (identical(_resume, resume)) _resume = null;
    }
    return binding.lifecycleState == AppLifecycleState.resumed;
  }

  void _locked() {
    if (_lock.locked) _seal();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resume?.complete();
      _resume = null;
      return;
    }
    if (_host != null || state != AppLifecycleState.inactive) {
      _seal();
    }
  }

  void _clear() {
    _shown = false;
    _password.clear();
    _title.clear();
    _user.clear();
  }

  void _seal({bool disposing = false, String? message}) {
    _epoch++;
    _resume?.complete();
    _resume = null;
    _host?.close();
    _host = null;
    _remote = null;
    _busy = false;
    _refresh = false;
    _selected = _folder = _peer = null;
    _page = _Page.home;
    _clear();
    _error = message;
    if (!disposing && mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lock.removeListener(_locked);
    WidgetsBinding.instance.removeObserver(this);
    _seal(disposing: true);
    _title.dispose();
    _user.dispose();
    _password.dispose();
    if (!_lock.isSet) unawaited(_lock.platform.secure(false));
    super.dispose();
  }

  Future<bool> _confirmPin() async =>
      await push<bool>(
        context,
        (_) => PinSetScreen(lock: _lock, mode: PinSetMode.ask),
      ) ==
      true;

  bool _needsPin = false;

  Future<void> _setPin() async {
    if (_lock.isSet || !_needsPin || _busy || !widget.grant()) return;
    await push<void>(
      context,
      (_) => PinSetScreen(lock: _lock, mode: PinSetMode.set),
    );
    if (!mounted || !_lock.isSet) return;
    setState(() {
      _needsPin = false;
      _error = null;
    });
    // Creating a PIN does not authorize an unlock.
  }

  Future<void> _unlock({bool pin = false}) async {
    if (_busy || _host != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final attempt = ++_epoch;
    final account = vaultAccount();
    bool live() =>
        mounted &&
        attempt == _epoch &&
        widget.grant() &&
        account == vaultAccount() &&
        !_lock.locked &&
        vaultPlugin(_app) != null;
    try {
      if (account == null || !live()) {
        _error = 'Sign in on this device and enable the reviewed Vault plugin.';
        return;
      }
      await _lock.platform.secure(true);
      final bio = !pin && await _lock.askCanBiometric();
      if (!mounted || !live()) return;
      _needsPin = !bio && !_lock.isSet;
      if (_needsPin) {
        _error =
            'Set an Uplink PIN in App lock or enable device biometrics first.';
        return;
      }
      final ok = bio
          ? await _lock.askBiometric('Unlock Uplink Vault')
          : await _confirmPin();
      if (!live()) return;
      if (!ok) {
        _error = 'Authentication cancelled or unsuccessful. Try again.';
        return;
      }
      await VaultHost.waitForClose(account);
      if (!live() || !await _foreground() || !live()) {
        if (mounted && attempt == _epoch) {
          _error = 'Return to Uplink and try again.';
        }
        return;
      }
      final vault = await Vault.unlock(account, DeviceStore());
      if (!live() || !await _foreground() || !live()) {
        await vault.close();
        return;
      }
      _last = nowMs();
      _peer = widget.friend?.id;
      final host = _host = VaultHost(
        _app,
        vault,
        () =>
            mounted &&
            attempt == _epoch &&
            widget.grant() &&
            nowMs() >= _last &&
            nowMs() - _last < 60000,
        (peer, grant) {
          if (peer == widget.friend?.id &&
              grant == widget.card?.id &&
              _host != null) {
            if (_refresh) {
              _seal(message: 'Access changed. Unlock to check again.');
              return;
            }
            _remote = null;
            _shown = false;
            setState(() {});
            unawaited(_read(_host!));
          }
        },
        () {
          if (mounted) setState(() {});
        },
      );
      if (widget.card != null) {
        _page = _Page.received;
        setState(() {});
        await _read(host);
      }
    } catch (_) {
      if (mounted && attempt == _epoch) {
        _seal(
          message:
              'Could not unlock the vault. Check device key storage and try again.',
        );
      }
    } finally {
      if (mounted && attempt == _epoch) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _read(VaultHost host) async {
    if (_refresh || !identical(host, _host)) return;
    _refresh = true;
    try {
      final data = await host.exchange.request(
        widget.friend!.id,
        widget.card!.id,
      );
      if (!mounted || !identical(host, _host) || !host.active) return;
      setState(() {
        // A reveal applies only to the value the user chose. A refresh may
        // replace it or leave a different item as the sole selection.
        final previous = _remote?.items
            .where((s) => s.id == _selected)
            .firstOrNull;
        final selected = data.items.length == 1
            ? data.items.single
            : data.items.where((s) => s.id == _selected).firstOrNull;
        if (previous == null ||
            previous.id != selected?.id ||
            previous.value != selected?.value) {
          _shown = false;
        }
        _selected = selected?.id;
        _remote = data;
        _sinceRefresh
          ..reset()
          ..start();
      });
    } catch (_) {
      if (mounted && identical(host, _host)) {
        _seal(
          message:
              'Unavailable. Both friends must verify safety numbers and keep Vault open. The share may have expired or been used.',
        );
      }
    } finally {
      if (identical(host, _host)) _refresh = false;
    }
  }

  Future<void> _run(Future<void> Function(VaultHost host) fn) async {
    final host = _host;
    if (host == null || _busy || !host.active) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await fn(host);
    } catch (_) {
      if (identical(host, _host)) {
        if (!host.active) {
          _seal(message: 'Secure storage unavailable. No secret was released.');
          return;
        }
        _error =
            'Could not complete that action. Check the details and connection.';
      }
    } finally {
      if (mounted && identical(host, _host)) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  void _to(_Page page, {String? id, bool collection = false}) {
    if (_host?.active != true) return;
    _clear();
    setState(() {
      _selected = id;
      _page = page;
      _error = null;
      _collection = collection;
      _folder = null;
      _kind = SecretKind.login;
      _once = false;
      _life = Lifetime.day;
      if (page == _Page.share) _peer = widget.friend?.id;
    });
  }

  void _edit([Secret? item]) {
    _to(_Page.edit, id: item?.id);
    if (item != null) {
      _kind = item.kind;
      _folder = item.folder;
      _title.text = item.title;
      _user.text = item.user;
      _password.text = item.value;
    }
  }

  void _save() => _run((host) async {
    if (_title.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() {
        _error = 'Enter a title and a secret.';
      });
      return;
    }
    final item = Secret(
      _title.text.trim(),
      _kind,
      _user.text,
      _password.text,
      id: _selected,
      folder: _folder,
    );
    final v = host.vault;
    final old = v.items.where((s) => s.id == item.id).firstOrNull;
    final affected = v.grants
        .where(
          (g) =>
              g.target == item.id ||
              g.target == item.folder ||
              g.target == old?.folder,
        )
        .toList();
    await v.save(item);
    for (final g in affected) {
      unawaited(host.exchange.changed(g));
    }
    if (identical(host, _host)) {
      _to(widget.chat == null ? _Page.detail : _Page.confirmText, id: item.id);
    }
  });

  void _send() => _run((host) async {
    final id = _peer;
    final friend = id == null ? null : Buddies.instance.byId(id);
    if (friend == null || !host.verified(friend.id)) denied();
    final grant = await host.vault.share(
      _selected!,
      friend.id,
      _life,
      collection: _collection,
      once: _once,
    );
    var sent = false;
    try {
      if (!host.verified(friend.id)) denied();
      sent = await Friends.instance.sendText(
        '@${friend.username}',
        VaultCard(grant.id, grant.once, grant.expires).text,
      );
    } finally {
      if (!sent && !host.vault.closed) await host.vault.revoke(grant.id);
    }
    if (!sent) denied();
    if (mounted && identical(host, _host)) {
      _to(_Page.access);
      toast(
        context,
        'Card sent. Keep Vault open while your friend unlocks it.',
      );
    }
  });

  void _remove(Secret item) {
    final host = _host!;
    showChoices(
      context,
      title: 'Delete this item and end its shares?',
      choices: [
        Choice('Delete item', Lucide.trash, () {
          if (!identical(_host, host)) return;
          _run((h) async {
            final affected = h.vault.grants
                .where((g) => g.target == item.id || g.target == item.folder)
                .toList();
            await h.vault.delete(item.id);
            for (final g in affected) {
              unawaited(h.exchange.changed(g));
            }
            if (identical(_host, h)) _to(_Page.home);
          });
        }, danger: true),
      ],
    );
  }

  void _back() {
    if (_page == _Page.received &&
        (_remote?.items.length ?? 0) > 1 &&
        _selected != null) {
      setState(() {
        _selected = null;
        _shown = false;
      });
    } else if (_page == _Page.received || _page == _Page.home) {
      _seal();
      Navigator.of(context).maybePop();
    } else {
      _to(_Page.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    final open = host != null && host.active;
    final t = context.tokens;
    return GhostPage(
      title: 'Uplink Vault',
      titleWidget: const SettingsTitle('Uplink Vault'),
      rule: true,
      onBack: _back,
      actions: [
        if (open)
          IconTap(icon: Lucide.lock, label: 'Lock now', onPressed: _seal),
      ],
      body: Listener(
        onPointerDown: (_) => _last = nowMs(),
        onPointerSignal: (_) => _last = nowMs(),
        child: Focus(
          onKeyEvent: (_, _) {
            _last = nowMs();
            return KeyEventResult.ignored;
          },
          child: ListView(
            key: ValueKey((open, _page, _selected)),
            padding: const EdgeInsets.all(18),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 580),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(_error!, style: pageText(t, 14)),
                        ),
                      if (!open) ...[
                        _Panel(
                          title: 'Vault locked',
                          caption: widget.card == null
                              ? 'Your encrypted items stay on this device. Unlock with biometrics or your Uplink PIN.'
                              : 'From @${widget.friend!.username}. Unlocking requests access now. A one-time share is spent even if delivery fails.',
                          action: _busy ? 'Checking…' : 'Unlock Vault',
                          onTap: _busy ? null : _unlock,
                        ),
                        if (_needsPin && !_lock.isSet)
                          _row('Set up App lock PIN', Lucide.lock, _setPin),
                        if (_lock.isSet && _lock.canBiometric)
                          _row(
                            'Use Uplink PIN',
                            Lucide.lock,
                            () => _unlock(pin: true),
                          ),
                      ] else
                        ...switch (_page) {
                          _Page.home => _home(),
                          _Page.edit => _editor(),
                          _Page.folder => _newFolder(),
                          _Page.detail => _detail(
                            _vault.items.firstWhere((s) => s.id == _selected),
                            false,
                          ),
                          _Page.received => _received(),
                          _Page.share => _share(),
                          _Page.confirmText => _confirmText(),
                          _Page.access => _access(),
                        },
                      const SizedBox(height: 22),
                      Text(
                        'Locks after one minute of inactivity or when you leave. No cloud backup or recovery.',
                        style: pageText(
                          t,
                          13,
                          color: t.color('app-ink-2'),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
    String title,
    LucideIcon icon,
    VoidCallback? tap, {
    String? hint,
  }) => SettingRow(
    label: title,
    icon: AppIcon(icon, size: 18),
    hint: hint == null ? null : Text(hint),
    disabled: _busy,
    onPress: _busy ? null : tap,
  );

  // Never send item titles, usernames or notes through UsageLabeled controls.
  Widget _entry(String title, String hint, LucideIcon icon, VoidCallback tap) {
    final t = context.tokens;
    return SettingRowBox(
      child: Semantics(
        button: true,
        child: HoverTarget(enabled: !_busy, child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                AppIcon(icon, size: 20),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: pageText(t, 16, weight: 'bold'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        hint,
                        style: pageText(t, 13, color: t.color('app-ink-2')),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const AppIcon(Lucide.chevronRight, size: 16),
              ],
            ),
          ),
        )),
      ),
    );
  }

  static const gap = SizedBox(height: 18);
  List<Widget> _confirmText() {
    final chat = widget.chat!;
    final item = _vault.items.firstWhere((s) => s.id == _selected);
    return [
      _Panel(
        title: chat.unencrypted
            ? 'Send to an unencrypted chat?'
            : 'Send without Vault protection?',
        caption:
            'Send the value of “${item.title}” to ${chat.destination} as a normal message? '
            '${chat.unencrypted ? 'This message is not end-to-end encrypted.' : 'Uplink cannot guarantee end-to-end encryption for this message.'} '
            'Anyone with access to the chat can save or forward it. You cannot revoke it.',
        action: 'Send anyway',
        onTap: _busy
            ? null
            : () => _run((host) async {
                if (_page != _Page.confirmText ||
                    _selected != item.id ||
                    ModalRoute.of(context)?.isCurrent != true) {
                  return;
                }
                await chat.send(item.value);
                if (mounted && identical(host, _host)) _backToChat();
              }),
      ),
      gap,
      _row('Cancel', Lucide.x, () => _to(_Page.home)),
    ];
  }

  void _backToChat() {
    _seal();
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  List<Widget> _home() {
    final items = _vault.items;
    final chat = widget.chat;
    if (chat != null) {
      return [
        PaneSection(
          title: 'Share with ${chat.destination}',
          description: const Text(
            'Choose one item. Only its secret value will be sent, after confirmation.',
          ),
          children: [
            if (items.isEmpty)
              _row('Save your first secret', Lucide.keyRound, () => _edit()),
            for (final s in items)
              _entry(
                s.title,
                s.kind.title,
                Lucide.lockKeyhole,
                () => _to(_Page.confirmText, id: s.id),
              ),
          ],
        ),
      ];
    }
    final folders = _vault.folders;
    final count = _vault.grants.where((g) => g.active(nowMs())).length;
    return [
      _Panel(
        title: widget.friend == null
            ? 'Personal vault'
            : 'Share with @${widget.friend!.username}',
        caption: widget.friend == null
            ? '${items.length} saved · $count active shares\nKeep Vault open for friends to request access.'
            : 'Select an item or collection to choose how long your friend has access.',
        action: 'Add an item',
        onTap: () => _edit(),
      ),
      gap,
      PaneSection(
        title: 'Sharing',
        children: [
          _row(
            'Manage access',
            Lucide.users,
            () => _to(_Page.access),
            hint: 'Review permissions and revoke shares',
          ),
          _row('New collection', Lucide.folderPlus, () => _to(_Page.folder)),
        ],
      ),
      gap,
      if (folders.isNotEmpty) ...[
        PaneSection(
          title: 'Collections',
          children: [
            for (final f in folders.entries)
              _entry(
                f.value,
                '${items.where((s) => s.folder == f.key).length} items · Share collection',
                Lucide.folder,
                () => _to(_Page.share, id: f.key, collection: true),
              ),
          ],
        ),
        gap,
      ],
      PaneSection(
        title: 'Your items',
        children: [
          if (items.isEmpty)
            _row(
              'Save your first secret',
              Lucide.keyRound,
              () => _edit(),
              hint: 'Login, PIN, Wi-Fi or secure note',
            ),
          for (final s in items)
            _entry(
              s.title,
              [
                s.kind.title,
                if (s.folder != null) folders[s.folder]!,
              ].join(' · '),
              Lucide.lockKeyhole,
              () => _to(
                widget.friend == null ? _Page.detail : _Page.share,
                id: s.id,
              ),
            ),
        ],
      ),
    ];
  }

  Widget _field(
    String label,
    TextEditingController c, {
    bool secret = false,
    int max = 80,
  }) => SettingRowBox(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GlacierInput(
        controller: c,
        placeholder: label,
        ariaLabel: label,
        type: secret ? GlacierInputType.password : GlacierInputType.text,
        autoCorrect: false,
        autoComplete: 'off',
        autoCapitalize: TextCapitalization.none,
        spellCheck: false,
        maxLength: max,
        disabled: _busy,
      ),
    ),
  );

  List<Widget> _newFolder() => [
    PaneSection(
      title: 'New collection',
      children: [
        _field('Collection name', _title, max: 60),
        _row(
          'Create collection',
          Lucide.check,
          () => _run((host) async {
            await host.vault.createFolder(_title.text);
            if (identical(host, _host)) _to(_Page.home);
          }),
          hint: 'Assign items when you add or edit them.',
        ),
      ],
    ),
  ];

  List<Widget> _editor() {
    final folders = _vault.folders;
    final readers = _vault.grants
        .where(
          (g) =>
              g.active(nowMs()) &&
              (g.target == _folder || g.target == _selected),
        )
        .toList();
    return [
      PaneSection(
        title: _selected == null ? 'Add an item' : 'Edit item',
        children: [
          _row(
            'Type',
            Lucide.keyRound,
            () => showChoices(
              context,
              choices: [
                for (final k in SecretKind.values)
                  Choice(k.title, Lucide.check, () {
                    if (mounted) {
                      setState(() {
                        _kind = k;
                      });
                    }
                  }),
              ],
            ),
            hint: _kind.title,
          ),
          _field('Title', _title),
          _field(
            _kind == SecretKind.wifi
                ? 'Network name'
                : 'Username or reference (optional)',
            _user,
            max: 160,
          ),
          _field(
            _kind == SecretKind.note
                ? 'Private note'
                : _kind == SecretKind.pin
                ? 'PIN'
                : 'Password',
            _password,
            secret: true,
            max: 2048,
          ),
          if (_kind != SecretKind.note)
            _row(
              _kind == SecretKind.pin
                  ? 'Generate 6-digit PIN'
                  : 'Generate 24-character password',
              Lucide.sparkles,
              () {
                _password.text = generatePassword(
                  length: _kind == SecretKind.pin ? 6 : 24,
                  numeric: _kind == SecretKind.pin,
                );
              },
            ),
        ],
      ),
      if (folders.isNotEmpty) ...[
        gap,
        PaneSection(
          title: 'Collection',
          children: [
            _entry(
              'No collection',
              'Only individual shares apply',
              _folder == null ? Lucide.check : Lucide.lock,
              () => setState(() => _folder = null),
            ),
            for (final e in folders.entries)
              _entry(
                e.value,
                'Include in this collection',
                _folder == e.key ? Lucide.check : Lucide.folder,
                () => setState(() => _folder = e.key),
              ),
          ],
        ),
      ],
      gap,
      if (readers.isNotEmpty)
        Text(
          'Saving shares this version with ${readers.map((g) => _who(g.peer)).toSet().join(', ')}.',
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: MarketButton(
          label: 'Save item',
          icon: Lucide.check,
          onPress: _busy ? null : _save,
          look: MarketButtonLook.filled,
          large: true,
        ),
      ),
    ];
  }

  List<Widget> _detail(Secret item, bool remote) {
    final t = context.tokens;
    return [
      Text(item.title, style: pageText(t, 22, weight: 'bold')),
      gap,
      PaneSection(
        title: remote
            ? 'Shared by @${widget.friend!.username} · ${_remaining(_remote!.expires)}'
            : item.kind.title,
        children: [
          if (item.user.isNotEmpty)
            _row('Account or network', Lucide.userRound, null, hint: item.user),
          SettingRowBox(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                _shown ? item.value : '••••••••••••',
                style: pageText(t, 18),
              ),
            ),
          ),
          _row(
            _shown ? 'Hide secret' : 'Reveal secret',
            _shown ? Lucide.eyeOff : Lucide.eye,
            () => setState(() {
              _shown = !_shown;
            }),
          ),
          _row(
            'Copy secret',
            Lucide.copy,
            () => _run((host) async {
              await _copy(item.value);
              if (mounted && identical(host, _host)) {
                toast(context, 'Copied. Clears in 30 seconds if unchanged.');
              }
            }),
            hint: 'Clipboard history and other devices may keep a copy.',
          ),
        ],
      ),
      gap,
      if (!remote)
        PaneSection(
          title: 'Manage',
          children: [
            _row(
              'Share secret',
              Lucide.send,
              () => _to(_Page.share, id: item.id),
            ),
            _row('Edit item', Lucide.pencil, () => _edit(item)),
            _row('Delete item', Lucide.trash, () => _remove(item)),
          ],
        ),
    ];
  }

  List<Widget> _received() {
    final r = _remote;
    if (r == null) {
      return [const Text('Checking access with the sharing device…')];
    }
    final selected = r.items.where((s) => s.id == _selected).firstOrNull;
    if (selected != null) return _detail(selected, true);
    return [
      PaneSection(
        title: 'Shared by @${widget.friend!.username}',
        children: [
          for (final s in r.items)
            _entry(
              s.title,
              s.kind.title,
              Lucide.lock,
              () => setState(() {
                _selected = s.id;
                _shown = false;
              }),
            ),
        ],
      ),
    ];
  }

  String _who(String id) {
    final b = Buddies.instance.byId(id);
    return b == null
        ? 'Former friend · ${id.substring(0, 6)}'
        : '@${b.username}';
  }

  List<Widget> _share() {
    final friends = Buddies.instance.shownFriends.where(
      (b) => b.state == 'yes',
    );
    final items = _vault.items;
    final target = _collection
        ? _vault.folders[_selected]!
        : items.firstWhere((s) => s.id == _selected).title;
    final empty = _collection && !items.any((s) => s.folder == _selected);
    return [
      PaneSection(
        title: _collection ? 'Shared collection' : 'Share secret',
        children: [
          _row('Sharing', Lucide.lock, null, hint: target),
          if (_peer == null) ...[
            if (friends.isEmpty)
              _row('Add a friend first', Lucide.userPlus, null),
            for (final b in friends)
              _entry(
                '@${b.username}',
                verifiedBuddy(_app, b.id)
                    ? 'Verified'
                    : 'Compare safety numbers',
                Lucide.shieldCheck,
                () async {
                  if (!verifiedBuddy(_app, b.id)) {
                    await showFriendSafetyNumber(context, b);
                  }
                  if (mounted && _host != null && verifiedBuddy(_app, b.id)) {
                    setState(() {
                      _peer = b.id;
                    });
                  }
                },
              ),
          ] else ...[
            _row(
              'Recipient',
              Lucide.userCheck,
              widget.friend == null
                  ? () => setState(() {
                      _peer = null;
                    })
                  : null,
              hint: _who(_peer!),
            ),
            _row(
              'Expires',
              Lucide.clock,
              () => showChoices(
                context,
                choices: [
                  for (final d in Lifetime.values)
                    Choice(d.label, Lucide.clock, () {
                      if (mounted) {
                        setState(() {
                          _life = d;
                        });
                      }
                    }),
                ],
              ),
              hint: _life.label,
            ),
            if (!_collection)
              SettingRow(
                label: 'One-time access',
                icon: const AppIcon(Lucide.eye, size: 18),
                hint: const Text(
                  'Spent on the first authorized request, even if delivery fails.',
                ),
                control: GlacierSwitch(
                  checked: _once,
                  ariaLabel: 'One-time access',
                  onCheckedChange: (v) => setState(() {
                    _once = v;
                  }),
                ),
              ),
          ],
        ],
      ),
      gap,
      if (_collection)
        Text(
          empty
              ? 'Add an item to this collection before sharing.'
              : 'This includes current and future items in the collection.',
        ),
      if (_peer != null && !empty) ...[
        _Panel(
          title: 'Send a locked card',
          caption:
              'Both devices must have Vault open. Your friend can save a copy. Revoke access and rotate the password to stop future use.',
          action: 'Share with ${_who(_peer!)}',
          onTap: _busy ? null : _send,
        ),
      ],
    ];
  }

  List<Widget> _access() {
    final shares = _vault.grants;
    final items = _vault.items;
    return [
      PaneSection(
        title: 'Manage access',
        description: const Text(
          'Revoke to block new requests. Change the original password to invalidate any saved copies.',
        ),
        children: [
          if (shares.isEmpty)
            _row('No outstanding shares', Lucide.shieldCheck, null),
          for (final g in shares)
            _entry(
              _who(g.peer),
              [
                g.collection
                    ? _vault.folders[g.target]!
                    : items.firstWhere((s) => s.id == g.target).title,
                if (g.once) 'One use',
                _remaining(g.expires),
                'Revoke',
              ].join(' · '),
              Lucide.userMinus,
              () => _run((host) async {
                await host.vault.revoke(g.id);
                unawaited(host.exchange.changed(g));
              }),
            ),
        ],
      ),
    ];
  }
}

Future<void> _copy(String value) async {
  await Clipboard.setData(ClipboardData(text: value));
  final key = NetCrypto.randomBytes(32);
  final digest = NetCrypto.hex(NetCrypto.hmac(key, utf8.encode(value)));
  Timer(const Duration(seconds: 30), () async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text != null &&
          NetCrypto.hex(NetCrypto.hmac(key, utf8.encode(text))) == digest) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      /* OS clipboard access may have been withdrawn. */
    } finally {
      key.fillRange(0, key.length, 0);
    }
  });
}
