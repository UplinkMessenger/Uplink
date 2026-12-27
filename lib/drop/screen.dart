// The panels of Drop (text and files to your other devices or a verified friend) and Share Location (one place, once).
// Opened from a chat, the shell and the Marketplace. What it sends goes through lib/drop/host.dart.
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../account/account.dart';
import '../art/app_icon.dart';
import '../desktop/platform.dart';
import '../files/file_platform.dart';
import '../files/files_store.dart';
import '../friends/buddies.dart';
import '../friends/file_card.dart';
import '../app/keys.dart';
import '../kit/settings_kit.dart';
import 'package:uplink_crypto/crypto.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../ui/common/common.dart' hide clock;
import '../ui/plugins_page/market_parts.dart';
import '../ui/account/safety_number_ui.dart';
import '../vault/host.dart' show verifiedBuddy;
import '../files/chat_uploads.dart' show OutgoingFile;
import 'host.dart';
import 'street_map.dart';
import 'wire.dart';

bool _pulling = false;

bool receiveDrop(BuildContext context) => _requestDrop(context, Transfers.live);

bool _requestDrop(BuildContext context, Transfers? host) {
  final permit = host?.grant(false);
  if (host == null || permit == null || !permit()) return false;
  if (_pulling) return true;
  _pulling = true;
  unawaited(
    _receive(context, host, permit).whenComplete(() => _pulling = false),
  );
  return true;
}

List<Parcel> _recent(Transfers host, bool pin, String? peer) {
  final items = host.inbox(pin).toList();
  final order = core.dropRecent(peer, [for (final item in items) item.peer]);
  return [for (final i in order) items[i]];
}

Future<void> _receive(
  BuildContext context,
  Transfers host,
  Permit permit,
) async {
  final me = host.me!;
  Parcel? latest() => _recent(host, false, me).firstOrNull;
  if (latest() == null) {
    toast(context, 'Requesting text from your other devices…');
    try {
      await host.offer(me, null, permit);
    } catch (_) {
      if (context.mounted && permit()) toast(context, 'Could not reach your other devices.');
      return;
    }
  }
  if (!context.mounted || !permit()) return;
  final item = latest();
  if (item == null) {
    toast(
      context,
      'On your other device, open Drop and allow one clipboard request.',
    );
    return;
  }
  if (item.data['text'] case final String text) {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (permit() && context.mounted) {
        host.forget(item);
        toast(context, 'Copied from your device');
      }
    } catch (_) {
      if (context.mounted) toast(context, 'Clipboard unavailable');
    }
  } else {
    await openTransfer(context);
  }
}

Future<void> openTransfer(
  BuildContext context, {
  Buddy? friend,
  bool pin = false,
}) async {
  final host = Transfers.live;
  final permit = host?.grant(pin);
  if (host == null || permit == null || !permit()) {
    toast(context, 'Sign in and enable the plugin on this device.');
    return;
  }
  if (friend != null && !verifiedBuddy(host.app, friend.id)) {
    await showFriendSafetyNumber(context, friend);
    if (!context.mounted || !permit() || !verifiedBuddy(host.app, friend.id)) {
      return;
    }
  }
  final child = TransferPanel(
    host: host,
    permit: permit,
    friend: friend,
    pin: pin,
  );
  if (!pin) {
    await push<void>(context, (_) => child);
    return;
  }
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close Share Location',
    barrierColor: const Color(0x55091320),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            10,
            12,
            10,
            MediaQuery.viewInsetsOf(ctx).bottom + 12,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500, maxHeight: 678),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

class TransferPanel extends StatefulWidget {
  const TransferPanel({
    super.key,
    required this.host,
    required this.permit,
    required this.pin,
    this.friend,
    this.photoPlatform,
  });

  /// Which picker owns its results. Android supplies content URIs, iOS
  /// supplies temporary copies and a desktop supplies the original files.
  final String? photoPlatform;
  final Transfers host;
  final Permit permit;
  final bool pin;
  final Buddy? friend;
  @override
  State<TransferPanel> createState() => _Panel();
}

enum _Export { save, share, copy }

class _Panel extends State<TransferPanel> with WidgetsBindingObserver {
  Transfers get host => widget.host;
  bool get pin => widget.pin;
  bool get current => mounted && widget.permit();
  bool get visible => current && ModalRoute.of(context)?.isCurrent != false;
  late String? peer = core.dropTarget(
    fixed: widget.friend?.id,
    location: pin,
    account: host.me,
  );
  core.DropPicker get picker => core.dropPicker(
    widget.photoPlatform ?? PlatformInfo.operatingSystem,
  );
  final text = TextEditingController(), coords = TextEditingController();
  final targets = <String, GlobalKey>{};
  final shown = <Parcel>{};
  final picks = <PickedFile>[];
  bool busy = false, tiles = false, coarse = false;
  String? status;
  Pin? point;
  Pin? get preview => point?.rounded(coarse);
  Timer? armTimer;
  int armedUntil = 0;
  String name(String? id) => id == host.me
      ? 'My devices'
      : id == null
      ? 'Choose a friend'
      : '@${Buddies.instance.byId(id)?.username ?? "unavailable"}';

  @override
  void initState() {
    super.initState();
    host.addListener(_refresh);
    WidgetsBinding.instance.addObserver(this);
    if (!pin && FilePlatform.canDrop) {
      FilePlatform.recipientDrop = _dropped;
      FilePlatform.dropTarget(true);
    }
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        shown.removeWhere(
          (item) => !item.active || !host.inbox(true).contains(item),
        );
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _disarm();
  }

  void _disarm() {
    armTimer?.cancel();
    armTimer = null;
    if (host.armed == _answer) host.armed = null;
    armedUntil = 0;
    _refresh();
  }

  void _arm() {
    if (host.armed == _answer) {
      _disarm();
      return;
    }
    if (!visible) return;
    armTimer?.cancel();
    final duration = Duration(milliseconds: core.dropLifetime(true));
    armedUntil = clock() + duration.inMilliseconds;
    host.armed = _answer;
    armTimer = Timer(duration, _disarm);
    _refresh();
  }

  Future<String?> _answer() async {
    // A clipboard reply belongs to the permission that started the read.
    // A later grant must neither authorize this reply nor be consumed by it.
    final grant = armTimer;
    bool safe() => core.dropClipboardVisible(
      granted: grant != null,
      same: identical(grant, armTimer),
      visible: visible,
      resumed: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      now: clock(),
      until: armedUntil,
    );
    try {
      if (!safe()) return null;
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      return safe() ? data?.text : null;
    } finally {
      if (identical(grant, armTimer)) _disarm();
    }
  }

  @override
  void dispose() {
    if (FilePlatform.recipientDrop == _dropped) {
      FilePlatform.recipientDrop = null;
    }
    if (!pin && FilePlatform.canDrop) FilePlatform.dropTarget(false);
    host.removeListener(_refresh);
    WidgetsBinding.instance.removeObserver(this);
    armTimer?.cancel();
    if (host.armed == _answer) host.armed = null;
    text.dispose();
    coords.dispose();
    _discard(picks);
    super.dispose();
  }

  void _discard(List<PickedFile> files) {
    final groups = core.filesPickGroups([for (final f in files) f.owned], true);
    for (final group in groups) {
      for (final i in group.indices) {
        unawaited(File(files[i].path).delete().then<void>((_) {}, onError: (_) {}));
      }
    }
  }

  void _stage(List<PickedFile> files) {
    switch (core.dropStage(current, files.length)) {
      case core.DropStage.discard:
        _discard(files);
      case core.DropStage.many:
        _discard(files);
        setState(() => status = 'Choose up to five files.');
      case core.DropStage.review:
        _discard(picks);
        setState(() {
          picks
            ..clear()
            ..addAll(files);
          status = 'Review the files and recipient before sending.';
        });
    }
  }

  Future<void> _choose(String id) async {
    if (busy || !visible || widget.friend != null) return;
    if (id != host.me && !verifiedBuddy(host.app, id)) {
      final buddy = Buddies.instance.byId(id);
      if (buddy == null) return;
      await showFriendSafetyNumber(context, buddy);
      if (!current || !verifiedBuddy(host.app, id)) return;
    }
    setState(() {
      peer = id;
      status = null;
    });
  }

  void _dropped(List<String> paths, double x, double y) async {
    if (!visible || busy) return;
    for (final entry in targets.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          box.size.contains(box.globalToLocal(Offset(x, y)))) {
        final id = entry.key;
        if (peer != id) await _choose(id);
        if (visible && peer == id && !busy) {
          _stage([for (final p in paths) (path: p, owned: false)]);
        }
        return;
      }
    }
    setState(
      () => status = 'Drop files on a recipient’s avatar to select them.',
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || !current) return;
    setState(() {
      busy = true;
      status = null;
    });
    try {
      await action();
    } catch (_) {
      status = 'Could not complete this action. Check access and connection.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _paste() async {
    final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!current) return;
    switch (core.dropPaste(value)) {
      case core.DropPaste.overflow:
        status = 'Clipboard text exceeds 16 KB.';
      case core.DropPaste.text:
        _discard(picks);
        picks.clear();
        text.text = value!;
      case core.DropPaste.picture:
        final path = await MacPlatform.pasteImage();
        if (path != null) {
          _stage([(path: path, owned: false)]);
        } else {
          status = 'Copy text, a link or a supported image first.';
        }
    }
  }

  Future<void> _photos() async {
    final picker = this.picker;
    if (picker.content) {
      final photos = await Sms.instance.pickImages();
      if (core.dropStage(true, photos.length) == core.DropStage.many) {
        status = 'Choose up to five files.';
        return;
      }
      _stage(await FilePlatform.keepPicked(photos));
    } else {
      _stage([
        for (final p in await MacPlatform.pickPictures(most: picker.photos))
          (path: p, owned: picker.owned),
      ]);
    }
  }

  String _filename(String path) => core.filesUploadName(path: path, windows: PlatformInfo.isWindows, browser: false).name;

  Future<Json?> _files(Permit allowed) async {
    // Validate the whole selection before uploading. An invalid later
    // attachment should never leave earlier files on the relay.
    final paths = [for (final pick in picks) pick.path];
    final sizes = <int>[];
    for (final path in paths) {
      if (!allowed()) return null;
      sizes.add(await File(path).length());
    }
    final ready = core.filesPicks(paths: paths, sizes: sizes, windows: PlatformInfo.isWindows, assistant: false, drop: true);
    if (ready.problem != null) {
      status = ready.problem == 'many' ? 'Choose up to five files.' : 'Choose files up to 512 MB each.';
      return null;
    }
    final pending = [
      for (final (i, pick) in ready.picks.indexed)
        OutgoingFile(path: pick.path, name: pick.name, size: sizes[i], mime: pick.mime),
    ];
    final seed = NetCrypto.hex(NetCrypto.randomBytes(32));
    final channel = FileCard.channelOf(seed);
    final files = <SpaceFile>[];
    for (final file in pending) {
      if (!allowed()) return null;
      files.add(
        await FilesStore.instance.uploadForChat(
          channel,
          file,
          byName: '',
          thumbMost: ready.thumb,
          moved: () {},
        ),
      );
    }
    return {'files': FileCard(seed: seed, files: files).toJson()};
  }

  Future<void> _send() async {
    final id = peer;
    if (id == null) return;
    bool allowed() => current && id == peer && host.allowed(id, pin);
    if (!allowed()) {
      status = 'Check the recipient and verify the safety number first.';
      return;
    }
    final target = name(id);
    final payload = core.dropPayload(
      location: pin,
      files: picks.isNotEmpty,
      remote: picks.isNotEmpty &&
          id != host.me &&
          Buddies.instance.beyond(Buddies.instance.byId(id)!),
    );
    final Json? data;
    switch (payload) {
      case core.DropPayload.remote:
        status = 'Files require a friend on a compatible relay.';
        return;
      case core.DropPayload.pin:
        data = preview?.json;
      case core.DropPayload.files:
        data = await _files(allowed);
      case core.DropPayload.text:
        data = {'text': text.text};
    }
    if (!allowed() || data == null) return;
    if (!validParcel(data, location: pin)) {
      status = 'Enter text or a link up to 16 KB.';
      return;
    }
    final delivered = await host.offer(id, data, allowed, pin: pin);
    if (!current) return;
    if (!delivered) {
      status =
          'No confirmation. Both devices need Uplink open with this plugin enabled. Friends must verify each other.';
      return;
    }
    status = 'Received by $target';
    _discard(picks);
    picks.clear();
    text.clear();
    coords.clear();
    point = null;
    tiles = false;
    if (mounted && pin && widget.friend != null && visible) {
      toast(context, 'Pin delivered to $target');
      Navigator.of(context).pop();
    }
  }

  Future<void> _export(
    Parcel item,
    FileCard card,
    SpaceFile file,
    _Export action,
  ) async {
    if (!current || !item.active) return;
    final path = await FilesStore.instance.fetch(
      FileCard.channelOf(card.seed),
      file,
    );
    if (!current || !item.active) return;
    final digest = await shaOfFile(path);
    if (!core.dropExport(current: current, active: item.active, digest: digest, expected: file.sha)) {
      status = 'File expired or could not be verified.';
      return;
    }
    switch (action) {
      case _Export.copy:
        status = await FilePlatform.copyPicture(path, file.name)
            ? 'Picture copied'
            : 'Could not copy picture';
      case _Export.save:
        status = await FilePlatform.save(
          path,
          file.name,
          FileKind.mimeOf(file.name),
        );
      case _Export.share:
        await FilePlatform.share(path, file.name, FileKind.mimeOf(file.name));
    }
  }

  Widget _action(
    String label,
    LucideIcon icon,
    VoidCallback? onTap, {
    bool main = false,
  }) => MarketButton(
    label: label,
    icon: icon,
    onPress: busy ? null : onTap,
    look: main ? MarketButtonLook.filled : MarketButtonLook.ring,
    large: main,
  );
  Widget _note(String value) => Text(
    value,
    style: pageText(
      context.tokens,
      13,
      color: context.tokens.color('app-ink-2'),
      height: 1.4,
    ),
  );
  static const gap = SizedBox(height: 14);
  Widget _buttons(List<Widget> children) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
  Widget _input(TextEditingController controller, String label) => GlacierInput(
    controller: controller,
    placeholder: label,
    ariaLabel: label,
    autoCorrect: false,
    autoComplete: 'off',
    spellCheck: false,
    autoCapitalize: TextCapitalization.none,
    disabled: busy,
    maxLength: core.dropInputLimit(controller == coords),
  );

  Widget _avatar(String id, Buddy? buddy) {
    final active = id == peer;
    final avatar = Container(
      key: targets.putIfAbsent(id, () => GlobalKey()),
      width: 82,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: active ? const Color(0x202278ef) : null,
        border: Border.all(
          color: active ? const Color(0xff3383ed) : const Color(0x00000000),
        ),
      ),
      child: Column(
        children: [
          if (buddy == null)
            const SizedBox(
              height: 42,
              child: Center(child: AppIcon(Lucide.laptop, size: 30)),
            )
          else
            Avatar(
              size: 42,
              people: [
                Person(
                  address: '@${buddy.username}',
                  name: buddy.shown,
                  photo: buddy.picture.isEmpty ? null : buddy.picture,
                ),
              ],
            ),
          const SizedBox(height: 5),
          Text(
            buddy?.shown ?? 'My devices',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pageText(
              context.tokens,
              12,
              weight: active ? 'bold' : 'regular',
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      label: name(id),
      child: HoverTarget(child: GestureDetector(onTap: () => _choose(id), child: avatar)),
    );
  }

  Widget _recipient(core.DropRecipients targets, List<Buddy> friends) {
    final mine = targets.mine;
    final buddies = [for (final i in targets.buddies) friends[i]];
    if (!mine && buddies.isEmpty) {
      return _note('Add a friend by username to share.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: buddies.length + (mine ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              if (mine && i == 0) return _avatar(host.me!, null);
              final b = buddies[i - (mine ? 1 : 0)];
              return _avatar(b.id, b);
            },
          ),
        ),
        if (!pin && FilePlatform.canDrop)
          _note('Drag files onto an avatar, then confirm below.'),
      ],
    );
  }

  List<Widget> _dropControls() => [
    if (picks.isEmpty)
      _input(text, 'Text or link')
    else
      PaneSection(
        title: 'Ready to send',
        children: [
          for (final f in picks)
            SettingRow(
              icon: const AppIcon(Lucide.file),
              label: 'File',
              hint: Text(_filename(f.path)),
            ),
          SettingRow(
            icon: const AppIcon(Lucide.x),
            label: 'Clear files',
            onPress: busy
                ? null
                : () {
                    _discard(picks);
                    setState(picks.clear);
                  },
          ),
        ],
      ),
    gap,
    _buttons([
      _action('Paste', Lucide.clipboardPaste, () => _run(_paste)),
      if (FilePlatform.canPickPictures)
        _action('Photos', Lucide.image, () => _run(_photos)),
      if (FilePlatform.canPick)
        _action(
          'Files',
          Lucide.filePlus,
          // Ask for one extra so a picker that truncates the result cannot
          // silently stage a partial selection for the user to send.
          () => _run(
            () async =>
                _stage(await FilePlatform.pick(most: picker.files)),
          ),
        ),
    ]),
    gap,
    _note(
      peer == host.me
          ? 'All your connected devices with Drop enabled can receive this.'
          : 'Both of you need Drop enabled and each other’s safety numbers verified.',
    ),
  ];

  void _setPoint(Pin p) {
    if (!p.valid || busy) return;
    setState(() {
      point = p;
      coords.text = p.label;
      status = null;
    });
  }

  Future<void> _gps() async {
    try {
      final fix = await locateOnce(() => current);
      if (current && fix != null) {
        point = fix;
        coords.text = fix.label;
        return;
      }
    } catch (_) {}
    status =
        'Position unavailable. Check location access or enter coordinates.';
  }

  void _enter() {
    final entered = Pin.entered(coords.text);
    if (entered == null) {
      setState(
        () => status =
            'Use latitude, longitude. For example, 37.79549, -122.39370.',
      );
      return;
    }
    _setPoint(entered);
  }

  List<Widget> _pinControls() => [
    _buttons([
      if (!PlatformInfo.isLinux)
        _action('Use current location', Lucide.locateFixed, () => _run(_gps)),
      _action(
        tiles ? 'Hide map' : 'Load street map',
        Lucide.mapPinned,
        () => setState(() => tiles = !tiles),
      ),
    ]),
    const SizedBox(height: 8),
    _note(
      'Street tiles reveal the viewed area to OpenStreetMap and are cached on this device. GPS is optional.',
    ),
    if (tiles) ...[
      gap,
      SizedBox(
        height: 213,
        child: StreetMap(
          pin: preview,
          current: () => current && tiles,
          onPick: _setPoint,
        ),
      ),
      _note('Tap the map to move the pin.'),
    ],
    gap,
    Row(
      children: [
        Expanded(child: _input(coords, 'Latitude, longitude')),
        const SizedBox(width: 8),
        _action('Set', Lucide.check, _enter),
      ],
    ),
    gap,
    _buttons([
      for (final area in [false, true])
        _action(
          area ? 'Area' : 'Pin',
          area ? Lucide.mapPinned : Lucide.mapPin,
          () => setState(() => coarse = area),
          main: area == coarse,
        ),
      if (preview != null)
        Text(
          preview!.label,
          style: pageText(context.tokens, 14, weight: 'bold'),
        ),
    ]),
    const SizedBox(height: 6),
    _note(
      coarse
          ? 'Only coordinates rounded to 0.01° will be shared.'
          : 'Sends one point. Your friend can save it. No live tracking.',
    ),
  ];

  Widget _item(Parcel item) {
    final value = item.data['text'] as String?;
    final card = FileCard.fromJson(item.data['files']);
    final place = Pin.parse(item.data);
    final content = value ?? place?.label;
    final link = value == null ? null : Uri.tryParse(value);
    final url = core.dropLink(link?.scheme, link?.hasAuthority ?? false);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: PaneSection(
        children: [
          SettingRow(
            icon: AppIcon(
              pin
                  ? Lucide.mapPin
                  : card != null
                  ? Lucide.file
                  : url
                  ? Lucide.link
                  : Lucide.fileText,
            ),
            label: pin
                ? (place!.area ? 'Shared area' : 'Shared pin')
                : card != null
                ? 'Files'
                : url
                ? 'Link'
                : 'Text',
            hint: Text(
              '${item.from} · ${core.dropMinutes(item.until, clock())} min left',
            ),
            control: IconTap(
              icon: Lucide.trash,
              label: 'Dismiss',
              onPressed: () => host.forget(item),
            ),
          ),
          if (content != null)
            SettingRowBox(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(content, maxLines: 4, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 8),
                    _buttons([
                      _action(
                        'Copy',
                        Lucide.copy,
                        () => _run(() async {
                          if (item.active) {
                            await Clipboard.setData(
                              ClipboardData(text: content),
                            );
                            status = 'Copied';
                          }
                        }),
                      ),
                      if (place != null)
                        _action(
                          shown.contains(item) ? 'Hide map' : 'Load map',
                          Lucide.mapPinned,
                          () => setState(() {
                            if (!shown.remove(item)) shown.add(item);
                          }),
                        ),
                    ]),
                    if (place != null && shown.contains(item))
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: SizedBox(
                          height: 190,
                          child: StreetMap(
                            key: ObjectKey(item),
                            pin: place,
                            current: () => current && item.active,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (card != null)
            for (final file in card.files)
              SettingRowBox(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${file.name} · ${fileSize(file.size)}'),
                    _buttons([
                      if (FilePlatform.canSave)
                        _action(
                          'Save',
                          Lucide.arrowDownToLine,
                          () => _run(
                            () => _export(item, card, file, _Export.save),
                          ),
                        ),
                      if (FilePlatform.canShare)
                        _action(
                          'Share',
                          Lucide.share2,
                          () => _run(
                            () => _export(item, card, file, _Export.share),
                          ),
                        ),
                      if (FilePlatform.canCopyPicture &&
                          FileKind.drawsAsPicture(file.name))
                        _action(
                          'Copy picture',
                          Lucide.copy,
                          () => _run(
                            () => _export(item, card, file, _Export.copy),
                          ),
                        ),
                    ]),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = pin ? 'Share Location' : 'Drop';
    final recent = _recent(host, pin, widget.friend?.id);
    late final friends = pin && widget.friend != null
        ? const <Buddy>[]
        : Buddies.instance.shownFriends;
    late final recipients = core.dropRecipients(
      fixed: widget.friend?.id,
      location: pin,
      signedIn: Account.instance.signedIn,
      friends: [for (final b in friends) (id: b.id, state: b.state)],
    );
    final recipient = peer == null ? null : name(peer);
    final binding = Keys.instance.of(KeyCommand.receiveDrop)?.label;
    final friend = widget.friend;
    final active =
        widget.permit() &&
        (friend == null || verifiedBuddy(host.app, friend.id));
    return GhostPage(
      title: label,
      rule: true,
      back: !pin,
      actions: [
        if (pin)
          IconTap(
            icon: Lucide.x,
            label: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
      ],
      body: !active
          ? const Center(
              child: Text(
                'Reopen after checking plugin access and friend verification.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (pin && friend != null)
                          Row(
                            children: [
                              const AppIcon(Lucide.shieldCheck, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'To $recipient',
                                  style: pageText(
                                    context.tokens,
                                    16,
                                    weight: 'bold',
                                  ),
                                ),
                              ),
                              _note('One-time pin'),
                            ],
                          )
                        else
                          _recipient(recipients, friends),
                        gap,
                        if (pin) ..._pinControls() else ..._dropControls(),
                        gap,
                        ListenableBuilder(
                          listenable: pin ? coords : text,
                          builder: (_, _) => _action(
                            busy
                                ? 'Working…'
                                : recipient == null
                                ? 'Choose a recipient'
                                : pin
                                ? 'Send ${coarse ? "area" : "pin"} to $recipient'
                                : 'Send to $recipient',
                            Lucide.send,
                            core.dropSubmit(
                              chosen: recipient != null,
                              location: pin,
                              point: point?.label,
                              entry: coords.text,
                              words: text.text.isNotEmpty,
                              files: picks.isNotEmpty,
                            )
                                ? () => _run(_send)
                                : null,
                            main: true,
                          ),
                        ),
                        if (status != null) ...[
                          gap,
                          Semantics(liveRegion: true, child: _note(status!)),
                        ],
                        if (recipients.mine) ...[
                          gap,
                          PaneSection(
                            title: 'Between my devices',
                            children: [
                              SettingRow(
                                icon: const AppIcon(Lucide.clipboardPaste),
                                label: host.armed == _answer
                                    ? 'Cancel clipboard access'
                                    : 'Allow one clipboard request',
                                hint: Text(
                                  host.armed == _answer
                                      ? 'Waiting up to two minutes. Keep this screen open.'
                                      : 'For two minutes, another signed-in device can request your clipboard text once while this screen is active.',
                                ),
                                onPress: busy ? null : _arm,
                              ),
                              SettingRow(
                                icon: const AppIcon(Lucide.arrowDownToLine),
                                label: 'Receive Drop',
                                hint: const Text(
                                  'Copy the latest text from your devices or request it now.',
                                ),
                                value: binding == null ? null : Text(binding),
                                onPress: busy
                                    ? null
                                    : () => _requestDrop(context, host),
                              ),
                            ],
                          ),
                        ],
                        gap,
                        _note(
                          'End-to-end encrypted · Received items leave this inbox after 15 minutes. Saved copies may remain.',
                        ),
                        if (recent.isNotEmpty) ...[
                          gap,
                          Text(
                            pin ? 'Recent locations' : 'Received',
                            style: pageText(context.tokens, 17, weight: 'bold'),
                          ),
                          for (final item in recent) _item(item),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
