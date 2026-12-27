// The panel that makes a picture, sticker or reaction with an image plugin, and the entries to it in the pickers.
// The request is lib/mcp_images/mcp.dart. A picture joins the draft only when the person adds it.
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:path_provider/path_provider.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../mcp_images/codex.dart';
import '../../mcp_images/host.dart';
import '../../mcp_images/mcp.dart';
import '../../mcp_images/session.dart';
import '../../mcp_images/provider.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../chat/text_select_gestures.dart';

export '../../mcp_images/mcp.dart' show McpImageKind;

McpImageProvider? mcpProviderOf(BuildContext context, {String? id}) {
  final app = AppState.maybeOf(context);
  if (app == null) return null;
  final options = imagePlugins(app).toList();
  final selected = core.screenImageProviders([for (final e in options) e.plugin.pack.id], id).selected;
  return selected == null ? null : options[selected].provider;
}

bool mcpImagesEnabled(BuildContext context) => mcpProviderOf(context) != null;

Widget mcpImageMark(McpImageProvider provider, double size) => Image.memory(
  provider.icon,
  width: size,
  height: size,
  excludeFromSemantics: true,
  key: ValueKey('mcp-image-logo-${provider.name}'),
  errorBuilder: (_, _, _) => AppIcon(Lucide.image, size: size),
);

bool _multipleImages(BuildContext context) {
  final app = AppState.maybeOf(context);
  return app != null && core.screenImageProviders([for (final e in imagePlugins(app)) e.plugin.pack.id], null).multiple;
}

Choice createImageChoice(BuildContext context, VoidCallback create) {
  if (_multipleImages(context)) return Choice('Create image', Lucide.image, create);
  final provider = mcpProviderOf(context);
  return Choice(
    provider?.createLabel ?? 'Create image',
    Lucide.image,
    create,
    mark: provider == null ? null : mcpImageMark(provider, 18),
  );
}

/// One entry shared by the emoji and sticker pickers.
class McpImageEntry extends StatelessWidget {
  const McpImageEntry({super.key, required this.onCreate, this.reaction = false});
  final VoidCallback onCreate;
  final bool reaction;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final provider = mcpProviderOf(context);
    if (provider == null) return const SizedBox.shrink();
    final multiple = _multipleImages(context);
    final label = reaction
        ? 'Create a reaction image'
        : multiple
        ? 'Create image'
        : provider.createLabel;
    return Padding(
      padding: EdgeInsets.fromLTRB(t.space(3), t.space(2), t.space(3), 0),
      child: GlacierPressable(
        onPressed: onCreate,
        semanticLabel: label,
        builder: (_, state) => Container(
          padding: EdgeInsets.all(t.space(2)),
          decoration: BoxDecoration(
            color: t.color(state.pressed ? 'glacier-hover' : 'app-paper-3'),
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Row(
            children: [
              if (multiple) const AppIcon(Lucide.image, size: 19) else mcpImageMark(provider, 19),
              SizedBox(width: t.space(2)),
              Flexible(
                child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A generated attachment stays in memory until the user chooses Add to draft.
/// Only private copies created here are ever removed.
class McpImageMedia {
  const McpImageMedia(this.kind, this.bytes);
  final McpImageKind kind;
  final Uint8List bytes;

  Future<File> save() async {
    final dir = await getTemporaryDirectory();
    final random = Random.secure();
    final id = List.generate(12, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final prefix = kind == McpImageKind.image ? 'mcp' : 'ghost-sticker-mcp';
    final file = File('${dir.path}/$prefix-${kind.name}-$id.png');
    await file.create(exclusive: true);
    try {
      await file.writeAsBytes(bytes);
      return file;
    } catch (_) {
      await file.delete().ignoreErrors();
      rethrow;
    }
  }
}

extension on Future<FileSystemEntity> {
  Future<void> ignoreErrors() async {
    try {
      await this;
    } on FileSystemException {
      /* A temp file may already have been cleared. */
    }
  }
}

Future<void> attachMcpImage(
  BuildContext context, {
  required bool Function(String path, McpImageKind kind) attach,
  McpImageKind initial = McpImageKind.image,
  String? notice,
}) async {
  if (!context.mounted) return;
  final app = AppState.maybeOf(context);
  if (app == null) return;
  final options = imagePlugins(app).toList();
  McpImageProvider? selected;
  if (core.screenImageProviders([for (final e in options) e.plugin.pack.id], null).multiple) {
    await showChoices(
      context,
      title: 'Create with',
      choices: [
        for (final entry in options)
          Choice(
            entry.provider.title,
            Lucide.image,
            () => selected = entry.provider,
            mark: mcpImageMark(entry.provider, 18),
            hint: entry.provider.endpoint.host,
          ),
      ],
    );
    if (selected == null || !context.mounted) return;
  }
  final active = authorizeMcpImages(app, requested: selected);
  if (active == null) return;
  final media = await openMcpImages(context, requested: active.provider, initial: initial, notice: notice);
  if (media == null || !context.mounted || !active.current()) return;
  File? file;
  try {
    file = await media.save();
    if (!context.mounted) return;
    if (!active.current() || !attach(file.path, media.kind)) {
      toast(context, 'The destination or draft changed. Try again.');
      return;
    }
    file = null; // The normal attachment lifecycle now owns the file.
  } catch (_) {
    if (context.mounted) toast(context, 'Couldn’t attach the picture.');
  } finally {
    await file?.delete().ignoreErrors();
  }
}

Future<McpImageMedia?> openMcpImages(
  BuildContext context, {
  McpImageKind initial = McpImageKind.image,
  bool settings = false,
  McpImageProvider? requested,
  String? notice,
}) async {
  final app = AppState.maybeOf(context);
  if (app == null) return null;
  final enabled = authorizeMcpImages(app, requested: requested);
  if (enabled == null) return null;
  final session = McpImageSession(enabled.provider, app.choice('acct_address', ''), enabled.current);
  try {
    final result = await showPanel<McpImageMedia>(
      context,
      (_) => McpImagePanel(session: session, initial: initial, settings: settings, notice: notice),
      popover: true,
      localOnTouch: true,
      slideMs: 0,
    );
    return session.current ? result : null;
  } finally {
    session.close();
  }
}

class McpImagePanel extends StatefulWidget {
  const McpImagePanel({super.key, required this.session, this.initial = McpImageKind.image, this.settings = false, this.notice});
  final McpImageSession session;
  final McpImageKind initial;
  final bool settings;
  final String? notice;
  @override
  State<McpImagePanel> createState() => _McpImagePanelState();
}

class _McpImagePanelState extends State<McpImagePanel> {
  McpImageProvider get _provider => widget.session.provider;
  String get _name => _provider.title;
  final _prompt = TextEditingController(), _token = TextEditingController();
  final _focus = FocusNode();
  final _field = GlobalKey<EditableTextState>();
  late McpImageKind _kind = widget.initial;
  String? _busy, _error;

  /// The account is taken to be connected until it is known, as it nearly always is; nothing is made before then.
  /// [McpImagePanel.settings] is about the connection itself, and waits.
  late bool _connected = !widget.settings;
  bool _checked = false;
  core.ScreenImageInputs get _inputs => core.screenImageInputs(
    checked: _checked, prompt: _prompt.text, supported: McpImageCodex.supported,
    codexClient: _provider.codexClient.isNotEmpty, client: _provider.clientId.isNotEmpty, hasToken: core.circleSecret(_token.text) != null,
  );
  Uint8List? _picture;

  @override
  void initState() {
    super.initState();
    if (widget.settings) {
      _run('Checking connection…', () async => _connected = await widget.session.connected());
    } else {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    var connected = false;
    String? error;
    try {
      connected = await widget.session.connected();
    } catch (_) {
      error = McpImageProblem.network.message;
    }
    if (!mounted) return;
    setState(() {
      _connected = connected;
      _checked = true;
      _error = error;
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _prompt.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy != null || !mounted) return;
    setState(() {
      _busy = label;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final problem = e is McpImageProblem
          ? e
          : e is TimeoutException
          ? McpImageProblem.timeout
          : McpImageProblem.network;
      if (problem == McpImageProblem.auth) _connected = false;
      _error = problem.message;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _connect({bool codex = false, bool oauth = false}) => _run('Connecting to $_name…', () async {
    if (codex) {
      await widget.session.connectCodex(Sms.instance.openLink);
    } else {
      await widget.session.connect(token: _token.text, browser: oauth ? Sms.instance.openLink : null);
    }
    if (!mounted) return;
    _token.clear();
    _connected = true;
  });

  void _generate() {
    if (!_inputs.generate) return;
    FocusScope.of(context).unfocus();
    _run('Creating your ${_kind.label.toLowerCase()}…', () async {
      _picture = await widget.session.generate(_kind, _prompt.text);
    });
  }

  static const _paper = Color(0xff201d29);
  static const _peach = Color(0xffffdcad);
  static const _pink = Color(0xffffb6c5);

  Widget _button(String label, VoidCallback? tap, {bool primary = false, LucideIcon? icon, String? id}) {
    final t = context.tokens;
    final mobile = !t.desktopMenus;
    final ink = primary ? const Color(0xff28141a) : t.color('app-ink');
    return GlacierPressable(
      key: id == null ? null : ValueKey(id),
      semanticLabel: label,
      onPressed: tap,
      builder: (_, state) => Opacity(
        opacity: tap == null
            ? .52
            : state.pressed
            ? .78
            : 1,
        child: Container(
          // The transparent margin is still inside the pressable's hit area.
          margin: EdgeInsets.symmetric(vertical: mobile ? 3 : 0),
          constraints: BoxConstraints(minHeight: mobile ? 38 : 42),
          padding: EdgeInsets.symmetric(horizontal: mobile ? 11 : 15, vertical: 7),
          decoration: BoxDecoration(
            gradient: primary
                ? LinearGradient(colors: const [_peach, _pink])
                : null,
            color: primary ? null : t.color('app-paper-3'),
            borderRadius: BorderRadius.circular(50),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                AppIcon(icon, size: mobile ? 16 : 18, color: ink, wash: false),
                SizedBox(width: mobile ? 5 : 7),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: pageText(t, mobile ? t.lenOf('.8125rem') : t.fontSize('sm'), weight: 'semibold', color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(bool overArt) {
    final t = context.tokens;
    final ink = overArt ? const Color(0xffffffff) : t.color('app-ink');
    return Row(
      children: [
        mcpImageMark(_provider, 26),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.settings ? _provider.accountLabel : _provider.createLabel,
            style: pageText(t, t.lenOf('1.19rem'), weight: 'semibold', color: ink, tracking: -.45),
          ),
        ),
        const SizedBox(width: 6),
        DecoratedBox(
          decoration: BoxDecoration(color: overArt ? const Color(0x710b0b20) : t.color('app-paper-3'), shape: BoxShape.circle),
          child: IconTap(
            icon: Lucide.x,
            color: ink,
            size: 19,
            box: t.desktopMenus ? 34 : 40,
            label: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }

  Widget _composer() {
    final t = context.tokens;
    final edge = t.isDark ? const Color(0xff393344) : t.color('app-rule');
    final focusEdge = t.isDark ? _peach.withValues(alpha: .42) : t.color('app-accent');
    final inset = t.desktopMenus ? 16.0 : 10.0;
    return ListenableBuilder(
      listenable: _focus,
      builder: (_, child) => Container(
        key: const ValueKey('mcp-image-composer'),
        padding: EdgeInsets.fromLTRB(inset, 15, inset, t.desktopMenus ? 13 : 5),
        decoration: BoxDecoration(
          color: t.isDark ? const Color(0xff14121b) : t.color('app-paper'),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _focus.hasFocus ? focusEdge : edge),
        ),
        child: child,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _promptField(),
          SizedBox(height: t.desktopMenus ? 12 : 7),
          _formats(),
        ],
      ),
    );
  }

  Widget _formats() {
    final t = context.tokens;
    final size = t.lenOf(t.desktopMenus ? '.84375rem' : '.78125rem');
    final scale = MediaQuery.textScalerOf(context).scale(size);
    return LayoutBuilder(
      builder: (_, box) {
        final compact = box.maxWidth < scale * 21.5 || !t.desktopMenus;
        return Wrap(
          spacing: compact ? 2 : 4,
          runSpacing: 4,
          children: [
            for (final kind in McpImageKind.values)
              Semantics(
                selected: _kind == kind,
                child: GlacierPressable(
                  key: ValueKey('mcp-image-${kind.name}'),
                  semanticLabel: kind.label,
                  onPressed: () => setState(() {
                    _kind = kind;
                    _error = null;
                  }),
                  builder: (_, state) {
                    final selected = _kind == kind;
                    final ink = selected
                        ? (t.isDark ? const Color(0xffffcdbd) : const Color(0xff672f32))
                        : (t.isDark ? const Color(0xffc4bfd0) : t.color('app-ink-2'));
                    final icon = switch (kind) {
                      McpImageKind.reaction => LucideMore.smile,
                      McpImageKind.image => Lucide.image,
                      McpImageKind.sticker => Lucide.sticker,
                    };
                    return Container(
                      margin: EdgeInsets.symmetric(vertical: t.desktopMenus ? 0 : 5),
                      constraints: const BoxConstraints(minHeight: 34),
                      padding: EdgeInsets.symmetric(vertical: 6, horizontal: compact ? 6 : 10),
                      decoration: BoxDecoration(
                        color: selected
                            ? (t.isDark ? const Color(0xff423039) : const Color(0xffffe4d8))
                            : state.pressed
                            ? t.color('glacier-hover')
                            : null,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(icon, size: compact ? 14 : 16, color: ink, wash: false),
                          SizedBox(width: compact ? 4 : 6),
                          Flexible(
                            child: Text(
                              kind.label,
                              style: pageText(t, size, weight: 'semibold', color: ink),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _header(Color paper, {required bool preview}) {
    final t = context.tokens;
    if (preview || _provider.cover == null) {
      return Padding(padding: EdgeInsets.fromLTRB(t.space(4), t.space(3), t.space(3), 0), child: _heading(false));
    }
    return LayoutBuilder(
      builder: (_, box) {
        // Add sky on narrow screens to keep the title above the planet.
        const sky = Color(0xff0d145c);
        final height = (box.maxWidth / 2.25).clamp(155.0, 228.0);
        final extraSky = max(0.0, 55 - height * .24);
        return Stack(
          children: [
            const Positioned.fill(bottom: 4, child: ColoredBox(color: sky)),
            Positioned.fill(
              top: extraSky,
              bottom: 2,
              child: Image.memory(
                _provider.cover!,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                key: const ValueKey('mcp-image-cover'),
                filterQuality: FilterQuality.medium,
                fit: BoxFit.cover,
                alignment: const Alignment(.15, 0),
                excludeFromSemantics: true,
              ),
            ),
            Positioned.fill(
              top: extraSky,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .29, .73, .98],
                    colors: [sky, sky.withValues(alpha: 0), paper.withValues(alpha: 0), paper],
                  ),
                ),
              ),
            ),
            Container(
              constraints: BoxConstraints(minHeight: height + extraSky),
              alignment: AlignmentDirectional.topStart,
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(3), t.space(3), t.space(2)),
              child: _heading(true),
            ),
          ],
        );
      },
    );
  }

  Widget _promptField() {
    final t = context.tokens;
    final style = pageText(t, t.lenOf('1.0625rem'), weight: 'medium', height: 1.38, tracking: -.22, color: t.color('app-ink'));
    final hint = switch (_kind) {
      McpImageKind.image => 'An artist drawing a planet above the clouds',
      McpImageKind.sticker => 'A space frog waving hello',
      McpImageKind.reaction => 'A very surprised red panda',
    };
    return Semantics(
      label: 'Describe your creation',
      textField: true,
      key: const ValueKey('mcp-image-prompt'),
      child: Stack(
        children: [
          if (_prompt.text.isEmpty)
            IgnorePointer(
              child: Text(hint, style: style.copyWith(color: t.color('app-ink-2'))),
            ),
          TextSelectGestures(
            editableKey: _field,
            child: EditableText(
              key: _field,
              rendererIgnoresPointer: true,
              controller: _prompt,
              focusNode: _focus,
              style: style,
              cursorColor: t.isDark ? _peach : t.color('app-ink'),
              backgroundCursorColor: t.color('app-ink-3'),
              selectionColor: t.textSelection,
              selectionControls: GlacierTextSelectionControls(color: t.color('app-accent')),
              contextMenuBuilder: (_, editor) => GlacierTextSelectionToolbar(tokens: t, editable: editor),
              minLines: 2,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(1500)],
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }

  Widget _generateRow() {
    final t = context.tokens;
    final hint = t.color('app-ink-2');
    final mobile = !t.desktopMenus;
    final captionSize = mobile ? t.lenOf('.75rem') : t.fontSize('sm');
    final credits = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(Lucide.ticket, size: mobile ? 14 : 16, color: hint, wash: false),
        SizedBox(width: mobile ? 4 : 6),
        Flexible(
          child: Text('Uses $_name credits', style: pageText(t, captionSize, color: hint)),
        ),
      ],
    );
    final button = _button(
      'Generate ${_kind.label.toLowerCase()}',
      !_inputs.generate ? null : _generate,
      primary: true,
      icon: Lucide.wandSparkles,
      id: 'mcp-image-generate',
    );
    return LayoutBuilder(
      builder: (_, box) {
        final scaled = MediaQuery.textScalerOf(context).scale(captionSize);
        // Let the credit note wrap beside the button on compact phones.
        if (box.maxWidth < scaled * 20) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              credits,
              SizedBox(height: t.space(3)),
              button,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: credits),
            const SizedBox(width: 8),
            button,
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(3));
    final paper = t.isDark ? _paper : t.color('app-paper-2');
    final editing = _connected && !widget.settings && _busy == null && _picture == null;
    final pad = t.space(t.desktopMenus ? 5 : 4);
    Widget note(String s, {bool error = false}) =>
        Text(s, style: pageText(t, t.fontSize('sm'), color: t.color(error ? 'app-danger' : 'app-ink-2'), height: 1.35));
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy case final label?) ...[
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space(4)),
            child: GhostSpinner(label: label),
          ),
          gap,
          if (_connected) note('Closing this window stops waiting. $_name may still finish and charge credits.'),
        ] else if (!_connected) ...[
          note(
            'Connect your $_name account at ${_provider.endpoint.host}. Only the prompt and format are shared. Generation can use credits.',
          ),
          if (_inputs.codex) ...[
            gap,
            _button(
              'Connect through Codex',
              () => _connect(codex: true),
              primary: true,
              icon: Lucide.externalLink,
              id: 'mcp-image-codex',
            ),
            SizedBox(height: t.space(2)),
            note('Requires the Codex CLI on this computer. Approve the connection in your browser.'),
          ],
          if (_inputs.oauth) ...[gap, _button('Sign in with $_name', () => _connect(oauth: true), primary: true)],
          gap,
          GlacierInput(
            key: const ValueKey('mcp-image-token'),
            controller: _token,
            type: GlacierInputType.password,
            autoCorrect: false,
            spellCheck: false,
            autoCapitalize: TextCapitalization.none,
            ariaLabel: '$_name MCP access token',
            placeholder: '$_name MCP access token',
            onChange: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_inputs.token) _connect();
            },
          ),
          SizedBox(height: t.space(2)),
          _button('Connect with token', !_inputs.token ? null : () => _connect(), id: 'mcp-image-connect'),
        ] else if (widget.settings) ...[
          note('Connected on this device. Choose Create with $_name from a chat’s attachment or sticker menu.'),
          gap,
          _button(
            'Disconnect',
            () => _run('Disconnecting…', () async {
              await widget.session.disconnect();
              _connected = false;
            }),
          ),
          gap,
          note('Disconnecting removes access in Uplink. To revoke access, open the account settings on $_name.'),
        ] else if (_picture case final value?) ...[
          Container(
            height: t.lenOf(_kind == McpImageKind.image ? '14rem' : '10rem'),
            decoration: BoxDecoration(color: t.color('app-paper'), borderRadius: BorderRadius.circular(t.radius('md'))),
            clipBehavior: Clip.antiAlias,
            child: Image.memory(value, fit: BoxFit.contain, semanticLabel: 'Generated ${_kind.label.toLowerCase()}'),
          ),
          gap,
          note(
            _kind == McpImageKind.reaction
                ? 'Adds a reaction picture as an attachment.'
                : 'Preview your ${_kind.label.toLowerCase()} in the draft before sending.',
          ),
          if (widget.notice case final value?) ...[gap, note(value)],
          gap,
          Row(
            children: [
              Expanded(child: _button('Edit prompt', () => setState(() => _picture = null))),
              SizedBox(width: t.space(2)),
              Expanded(
                flex: 2,
                child: _button(
                  'Add to draft',
                  () => Navigator.of(context).pop(McpImageMedia(_kind, value)),
                  primary: true,
                  id: 'mcp-image-add',
                ),
              ),
            ],
          ),
        ] else ...[
          _composer(),
          if (_kind == McpImageKind.reaction) ...[gap, note('Reactions are sent as small picture attachments.')],
          SizedBox(height: t.space(t.desktopMenus ? 4 : 3)),
          _generateRow(),
        ],
        if (_error case final String problem) ...[gap, note(problem, error: true)],
      ],
    );
    final width = t.lenOf('31.75rem');
    return Padding(
      padding: EdgeInsets.only(bottom: t.desktopMenus ? 0 : MediaQuery.viewInsetsOf(context).bottom),
      child: PopoverBody(
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radius('xl')),
            child: ColoredBox(
              color: paper,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(paper, preview: _picture != null),
                    Padding(padding: EdgeInsets.fromLTRB(pad, editing ? 0 : t.space(4), pad, pad), child: body),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
