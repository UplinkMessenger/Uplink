/// Claude in a circle, on the screen (lib/circles/claude.dart): its face and AI tag on its answers in a chat, its section
/// in Circle settings › Plugins, and the page its Anthropic key is given on.
library;

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'boned.dart';
import '../analytics/analytics.dart';
import '../art/app_icon.dart';
import '../art/svg_path.dart' show svgPath;
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../circles/circles.dart';
import '../circles/claude.dart';
import '../claude/assistant.dart';
import '../plugins/company_marks.g.dart';
import '../circles/claude_fix.dart';
import '../plugins/notion.dart' show NotionCircle, NotionPlugin;
import '../kit/graphite.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_type.dart';
import '../platform_info.dart';
import '../voice/voice.dart' show SpaceKind;
import 'common.dart';
import '../l10n/words.dart';

/// Claude's own colour: the warm clay of its mark.
const claudeClay = Color(0xFFD97757);

/// The ivory Claude's spark is drawn on, as its app's icon has it.
const claudeIvory = Color(0xFFF0EEE6);
const codexBlue = Color(0xFF2865DF);
/// Local AI's green, as its circle in Settings (WalletHues.deposit).
const localGreen = Color(0xFF1FA971);
Color assistantColor(Assistant assistant) => switch (assistant) {
  Assistant.local => localGreen,
  Assistant.codex => codexBlue,
  Assistant.claude => claudeClay,
};

/// Claude's own mark, its spark: one path on a 24 by 24 square, from Simple Icons (simpleicons.org, CC0 1.0; read from
/// its Iconify package as tool/company_marks.py reads the companies' marks). Matt, 2026-12-01: "make Claude use the
/// right icon"; it was Lucide's sparkles. The mark is Anthropic's, drawn only to say who is talking.
const claudeMark = 'm4.714 15.956l4.718-2.648l.079-.23l-.08-.128h-.23l-.79-.048l-2.695-.073l-2.337-.097l-2.265-.122l-.57-.121l-.535-.704l.055-.353l.48-.321l.685.06l1.518.104l2.277.157l1.651.098l2.447.255h.389l.054-.158l-.133-.097l-.103-.098l-2.356-1.596l-2.55-1.688l-1.336-.972l-.722-.491L2 6.223l-.158-1.008l.656-.722l.88.06l.224.061l.893.686l1.906 1.476l2.49 1.833l.364.304l.146-.104l.018-.072l-.164-.274l-1.354-2.446l-1.445-2.49l-.644-1.032l-.17-.619a3 3 0 0 1-.103-.729L6.287.133L6.7 0l.995.134l.42.364l.619 1.415L9.735 4.14l1.555 3.03l.455.898l.243.832l.09.255h.159V9.01l.127-1.706l.237-2.095l.23-2.695l.08-.76l.376-.91l.747-.492l.583.28l.48.685l-.067.444l-.286 1.851l-.558 2.903l-.365 1.942h.213l.243-.242l.983-1.306l1.652-2.064l.728-.82l.85-.904l.547-.431h1.032l.759 1.129l-.34 1.166l-1.063 1.347l-.88 1.142l-1.263 1.7l-.79 1.36l.074.11l.188-.02l2.853-.606l1.542-.28l1.84-.315l.832.388l.09.395l-.327.807l-1.967.486l-2.307.462l-3.436.813l-.043.03l.049.061l1.548.146l.662.036h1.62l3.018.225l.79.522l.473.638l-.08.485l-1.213.62l-1.64-.389l-3.825-.91l-1.31-.329h-.183v.11l1.093 1.068l2.003 1.81l2.508 2.33l.127.578l-.321.455l-.34-.049l-2.204-1.657l-.85-.747l-1.925-1.62h-.127v.17l.443.649l2.343 3.521l.122 1.08l-.17.353l-.607.213l-.668-.122l-1.372-1.924l-1.415-2.168l-1.141-1.943l-.14.08l-.674 7.254l-.316.37l-.728.28l-.607-.461l-.322-.747l.322-1.476l.388-1.924l.316-1.53l.285-1.9l.17-.632l-.012-.042l-.14.018l-1.432 1.967l-2.18 2.945l-1.724 1.845l-.413.164l-.716-.37l.066-.662l.401-.589l2.386-3.036l1.439-1.882l.929-1.086l-.006-.158h-.055L4.138 18.56l-1.13.146l-.485-.456l.06-.746l.231-.243l1.907-1.312Z';

/// Claude's spark, [size] square, in [color] (its clay).
class ClaudeMark extends StatelessWidget {
  const ClaudeMark({super.key, required this.size, this.assistant = Assistant.claude, this.color});
  final Assistant assistant;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => assistant.isLocal ? AppIcon(LucideMore.cpu, size: size, color: color ?? const Color(0xFF168364)) : CustomPaint(key: ValueKey('${assistant.name}-mark'), size: Size.square(size), painter: _MarkPainter(color ?? assistantColor(assistant), assistant));
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color, this.assistant);
  final Assistant assistant;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(svgPath(assistant.isCodex ? companyMarks['openai.com']! : claudeMark), Paint()..color = color..isAntiAlias = true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color || old.assistant != assistant;
}

/// Claude's face on its answers: its clay spark on ivory, as its app's icon is.
class ClaudeFace extends StatelessWidget {
  const ClaudeFace({super.key, required this.size, this.square = false, this.assistant = Assistant.claude});
  final Assistant assistant;
  final double size;

  /// Dial-Up's: square, to fill its frame (DialupFace).
  final bool square;

  @override
  Widget build(BuildContext context) => Semantics(
        label: assistant.isLocal ? 'Local AI'.t : assistant.isCodex ? 'Codex'.t : 'Claude'.t,
        child: Container(
          key: ValueKey('${assistant.name}-face'),
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: assistant.isLocal ? const Color(0xFFE2F5EC) : assistant.isCodex ? const Color(0xFFE5EEFF) : claudeIvory, shape: square ? BoxShape.rectangle : BoxShape.circle),
          child: ClaudeMark(size: size * .62, assistant: assistant),
        ),
      );
}

/// "AI" beside Claude's name, where a person's badges would be.
class ClaudeTag extends StatelessWidget {
  const ClaudeTag({super.key, this.small = false, this.assistant = Assistant.claude});
  final Assistant assistant;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      key: ValueKey('${assistant.name}-tag'),
      padding: EdgeInsetsDirectional.only(start: t.space(1)),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 4 : 5, vertical: 1),
        decoration: BoxDecoration(color: assistantColor(assistant).withValues(alpha: .16), borderRadius: BorderRadius.circular(4)),
        child: Text('AI', style: pageText(t, small ? 9 : 10, weight: 'bold', color: assistantColor(assistant))),
      ),
    );
  }
}

/// The Claude section of a circle's plugins: which device answers, its key, the model, who may ask, and taking Claude
/// out.
class ClaudeCircleSection extends StatefulWidget {
  const ClaudeCircleSection({super.key, required this.circle, required this.edit, this.assistant = Assistant.claude});
  final Assistant assistant;
  final Circle circle;

  /// This device may change the circle.
  final bool edit;

  @override
  State<ClaudeCircleSection> createState() => _ClaudeCircleSectionState();
}

class _ClaudeCircleSectionState extends State<ClaudeCircleSection> {
  Assistant get assistant => widget.assistant;
  String get name => assistant.label;
  Circle get circle => widget.circle;
  bool get edit => widget.edit;

  String? _key;
  bool _read = false;

  @override
  void initState() {
    super.initState();
    ClaudeHost.of(assistant).addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(ClaudeCircleSection old) {
    super.didUpdateWidget(old);
    if (old.circle.seed == circle.seed) return;
    _read = false;
    _look();
  }

  @override
  void dispose() {
    ClaudeHost.of(assistant).removeListener(_look);
    super.dispose();
  }

  /// This device's own id read first, so it can be told apart from the account's other devices; then the key kept here.
  /// Asked again only as the host changes, not each time the page is drawn.
  Future<void> _look() async {
    final host = ClaudeHost.of(assistant);
    final seed = circle.seed;
    String? key;
    try {
      await host.deviceId();
      key = await host.keyFor(seed);
    } catch (_) {}
    if (!mounted || seed != circle.seed) return;
    setState(() {
      _key = key;
      _read = true;
    });
  }

  @override
  Widget build(BuildContext context) => _build(context, _key);

  Widget _build(BuildContext context, String? key) {
    final c = Circles.instance.bySeed(circle.seed) ?? circle;
    final me = Circles.instance.signer?.id;
    final answerer = AssistantCircle(assistant).hostOf(c);
    final device = AssistantCircle(assistant).deviceOf(c);
    final here = answerer != null && answerer == me && (device == null || device == ClaudeHost.of(assistant).deviceNow) && key != null;
    final where = AssistantCircle(assistant).hostNameOf(c);
    final model = AssistantCircle(assistant).modelOf(c);
    final everyone = c.manifest.everyone.contains(AssistantCircle(assistant).permission);
    return PaneSection(
      title: name,
      description: Text(answerer == null
          ? 'Connect an ${assistant.keyLabel} to answer @$name in ${c.name}. Questions and recent messages go to ${assistant.company}.'
          : 'Replies to @$name come from ${here ? 'this device' : where.isEmpty ? 'the answering device' : where} while Uplink is open. Questions and recent messages go to ${assistant.company}.'),
      children: [
        SettingRow(
          key: ValueKey('circle-${assistant.name}-key'),
          icon: AppIcon(Lucide.keyRound, size: 18),
          label: assistant.keyLabel,
          hint: Text(here
              ? 'Kept on this device alone, never in the circle\'s page.'
              : answerer != null
                  ? 'Kept on ${where.isEmpty ? 'the answering device' : where}. Give a key here to answer from this device instead.'
                  : 'From ${assistant.console} › API keys'),
          value: !_read && answerer == me && answerer != null ? const BonedText('Ends in abcd', label: null) : Text(here ? 'Ends in ${ClaudeHost.endOf(key)}' : (answerer != null ? 'Elsewhere' : (edit ? 'Add' : 'None'))),
          onPress: edit && !PlatformInfo.isWeb ? () => push<void>(context, (_) => ClaudeKeyScreen(seed: c.seed, assistant: assistant)) : null,
        ),
        if (answerer != null) ...[
          SettingRow(
            key: ValueKey('circle-${assistant.name}-model'),
            icon: ClaudeMark(size: 18, assistant: assistant),
            label: 'Model',
            value: Text(model.name),
            pressIsMenu: context.tokens.desktopMenus,
            onPress: !edit
                ? null
                : () => showChoices(context, title: assistant.isCodex ? 'Codex answers with'.t : 'Claude answers with'.t, choices: [
                      for (final m in AssistantCircle(assistant).models)
                        Choice(m.name, m.id == model.id ? Lucide.check : Lucide.sparkles, () async {
                          final ok = await ClaudeHost.of(assistant).setModel(c, m.id);
                          if (!ok && context.mounted) toast(context, 'Couldn\'t change the model');
                        }, hint: m.blurb, selected: m.id == model.id),
                    ]),
          ),
          // The feedback board Claude lists and files requests in, where the circle has Notion (lib/circles/claude_notion.dart).
          if (NotionCircle.tokenOf(c) != null && c.manifest.pluginOn(NotionPlugin.pluginId) == true)
            SettingRow(
              key: ValueKey('circle-${assistant.name}-board'),
              icon: AppIcon(Lucide.fileText, size: 18),
              label: 'Feedback board',
              hint: assistant.isCodex ? const Tr('A shared Notion database where Codex can read and file feedback.') : const Tr('A Notion database Claude can list and file bugs and ideas in. It reads the rest of the circle\'s Notion too.'),
              value: Text(AssistantCircle(assistant).boardOf(c) == null ? (edit ? 'Choose' : 'None') : 'Set'),
              onPress: edit ? () => push<void>(context, (_) => ClaudeBoardScreen(seed: c.seed, assistant: assistant)) : null,
            ),
          SettingRow(
            key: ValueKey('circle-${assistant.name}-everyone'),
            icon: AppIcon(Lucide.users, size: 18),
            label: 'Everyone can ask',
            hint: assistant.isCodex ? const Tr('When off, only roles with Ask Codex can ask. Each person can ask 15 questions an hour.') : const Tr('Off, only roles given Ask Claude can. Each person can ask 15 questions an hour.'),
            control: GlacierSwitch(
              checked: everyone,
              disabled: !Circles.instance.can(c, CirclePerm.roles),
              ariaLabel: 'Everyone can ask $name',
              onCheckedChange: (v) async {
                final now = c.manifest.everyone;
                final ok = await Circles.instance.setEveryone(c, v ? {...now, AssistantCircle(assistant).permission} : ({...now}..remove(AssistantCircle(assistant).permission)));
                if (!ok && context.mounted) toast(context, 'Couldn\'t change who can ask $name');
              },
            ),
          ),
          // Fixing Uplink from the chat, on the computer that answers (lib/circles/claude_fix.dart).
          if (here && ClaudeFixer.canHere && c.manifest.ownerId == me)
            SettingRow(
              key: ValueKey('circle-${assistant.name}-fixes'),
              icon: AppIcon(Lucide.gitBranch, size: 18),
              label: 'Fixes from chat',
              hint: assistant.isCodex ? const Tr('Use @Codex fix to work on Uplink in a separate branch on this computer.') : const Tr('You write @Claude fix and what\'s wrong, and Claude Code changes Uplink\'s code on this computer, on a branch of its own.'),
              onPress: () => push<void>(context, (_) => ClaudeFixScreen(seed: c.seed, assistant: assistant)),
            ),
          if (edit)
            SettingRow(
              key: ValueKey('circle-${assistant.name}-remove'),
              icon: AppIcon(Lucide.trash2, size: 18),
              label: assistant.isCodex ? 'Take Codex out'.t : 'Take Claude out'.t,
              hint: assistant.isCodex ? const Tr('Codex stops answering and this device forgets its key.') : const Tr('Claude stops answering, and the key is forgotten on this device.'),
              onPress: () => showChoices(context, title: 'Take $name out of ${c.name}?', choices: [
                Choice(assistant.isCodex ? 'Take Codex out'.t : 'Take Claude out'.t, Lucide.trash2, () async {
                  final ok = await ClaudeHost.of(assistant).stop(c);
                  if (context.mounted) toast(context, ok ? '$name is out of ${c.name}' : 'Couldn\'t change the circle');
                }, danger: true),
              ]),
            ),
        ],
      ],
    );
  }
}

/// The page Claude's Anthropic key is given on. Anthropic is asked whether the key is good before it is kept, so a
/// wrong one is said here; kept, it makes this device the one that answers for the circle.
class ClaudeKeyScreen extends StatefulWidget implements UsagePage {
  const ClaudeKeyScreen({super.key, required this.seed, this.assistant = Assistant.claude});
  final Assistant assistant;
  final String seed;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => '${assistant.name}/key';

  @override
  State<ClaudeKeyScreen> createState() => _ClaudeKeyScreenState();
}

class _ClaudeKeyScreenState extends State<ClaudeKeyScreen> {
  Assistant get assistant => widget.assistant;
  String get name => assistant.label;
  final _key = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = Circles.instance.bySeed(widget.seed);
    final key = _key.text.trim();
    if (_busy || key.isEmpty || c == null) return;
    if (!assistant.accepts(key)) {
      setState(() => _problem = assistant.isCodex ? 'Use an OpenAI API key from platform.openai.com/api-keys.' : 'That doesn\'t look like an Anthropic API key. One starts with sk-ant-; copy it from console.anthropic.com › API keys.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? why;
    try {
      await ClaudeHost.of(assistant).setUp(c, key);
    } on ClaudeError catch (e) {
      why = e.words;
    } catch (_) {
      why = 'Could not save the key on this device.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = why;
    });
    if (why != null) return;
    _key.clear();
    toast(context, '$name is in ${c.name}. Anyone who may ask can write @$name in its spaces.');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = Circles.instance.bySeed(widget.seed);
    final pad = EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom);
    return GhostPage(
      title: assistant.keyLabel,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(padding: pad, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: [
          SettingsCallout(
            icon: AppIcon(Lucide.info, size: 18),
            child: Text('The key stays on this device, in its keychain. ${c?.name ?? 'The circle'}\'s members never hold it. $name answers from here while the app is open, and every question is paid for with this key, so give it a spending limit in ${assistant.company}\'s console.'),
          ),
          SizedBox(height: t.space(4)),
          PaneSection(
            title: 'The key',
            description: assistant.isCodex ? const Tr('Create a key for Uplink at platform.openai.com/api-keys and paste it here.') : const Tr('At console.anthropic.com, open API keys, make a key for Uplink, and copy it.'),
            children: [
              SettingRowBox(
                child: GlacierInput(
                  key: ValueKey('${assistant.name}-key-field'),
                  controller: _key,
                  type: GlacierInputType.password,
                  placeholder: assistant.isCodex ? assistant.keyHint : 'sk-ant-…'.t,
                  ariaLabel: assistant.keyLabel,
                  autoCorrect: false,
                  autoCapitalize: TextCapitalization.none,
                  size: GlacierFieldSize.md,
                  onChange: (_) => setState(() {}),
                  onSubmitted: (_) => _save(),
                ),
              ),
              SettingRow(
                key: ValueKey('${assistant.name}-key-save'),
                icon: AppIcon(Lucide.check, size: 18),
                label: _busy ? 'Asking ${assistant.company}…' : 'Answer from this device',
                disabled: _busy || _key.text.trim().isEmpty,
                onPress: _save,
              ),
            ],
          ),
          if (_problem != null)
            Padding(
              padding: EdgeInsets.only(top: t.space(3)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: EdgeInsetsDirectional.only(end: t.space(2), top: 2), child: AppIcon(Lucide.triangleAlert, size: 16, color: t.danger)),
                Expanded(child: Text(_problem!, key: ValueKey('${assistant.name}-key-problem'), style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.4))),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// The page Claude's feedback board is named on: a Notion database's link, shared with the circle's integration.
class ClaudeBoardScreen extends StatefulWidget implements UsagePage {
  const ClaudeBoardScreen({super.key, required this.seed, this.assistant = Assistant.claude});
  final Assistant assistant;
  final String seed;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => '${assistant.name}/board';

  @override
  State<ClaudeBoardScreen> createState() => _ClaudeBoardScreenState();
}

class _ClaudeBoardScreenState extends State<ClaudeBoardScreen> {
  Assistant get assistant => widget.assistant;
  String get name => assistant.label;
  final _link = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    final c = Circles.instance.bySeed(widget.seed);
    if (c == null) return;
    final ok = await ClaudeHost.of(assistant).setBoard(c, clear ? '' : _link.text);
    if (!mounted) return;
    if (!ok) {
      setState(() => _problem = 'That isn\'t a Notion link. Open the board in Notion, choose Share › Copy link, and paste it here.');
      return;
    }
    toast(context, clear ? '$name has no feedback board now' : '$name files feedback on that board now');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = Circles.instance.bySeed(widget.seed);
    final had = c != null && AssistantCircle(assistant).boardOf(c) != null;
    final pad = EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom);
    return GhostPage(
      title: 'Feedback board',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(padding: pad, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: [
          PaneSection(
            title: 'The board\'s link',
            description: assistant.isCodex ? const Tr('Share the database with the circle’s Notion integration so Codex can read and add feedback.') : const Tr('The Notion database where bugs and ideas are kept. Add the circle\'s Notion integration to it in Notion (••• › Connections), so Claude can read it and add to it.'),
            children: [
              SettingRowBox(
                child: GlacierInput(
                  key: ValueKey('${assistant.name}-board-field'),
                  controller: _link,
                  placeholder: 'https://www.notion.so/…'.t,
                  ariaLabel: 'The feedback board\'s Notion link',
                  autoCorrect: false,
                  autoCapitalize: TextCapitalization.none,
                  size: GlacierFieldSize.md,
                  onChange: (_) => setState(() {}),
                  onSubmitted: (_) => _save(),
                ),
              ),
              SettingRow(
                key: ValueKey('${assistant.name}-board-save'),
                icon: AppIcon(Lucide.check, size: 18),
                label: 'Use this board',
                disabled: _link.text.trim().isEmpty,
                onPress: _save,
              ),
              if (had)
                SettingRow(
                  key: ValueKey('${assistant.name}-board-clear'),
                  icon: AppIcon(Lucide.trash2, size: 18),
                  label: 'No feedback board',
                  onPress: () => _save(clear: true),
                ),
            ],
          ),
          if (_problem != null)
            Padding(
              padding: EdgeInsets.only(top: t.space(3)),
              child: Text(_problem!, key: ValueKey('${assistant.name}-board-problem'), style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.4)),
            ),
        ]),
      ),
    );
  }
}

/// Fixes from chat, for one circle, on this computer: on or off, the folder of Uplink's code, the space fixes are asked
/// for in, and what one may spend.
class ClaudeFixScreen extends StatefulWidget implements UsagePage {
  const ClaudeFixScreen({super.key, required this.seed, this.assistant = Assistant.claude});
  final Assistant assistant;
  final String seed;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => '${assistant.name}/fix';

  @override
  State<ClaudeFixScreen> createState() => _ClaudeFixScreenState();
}

class _ClaudeFixScreenState extends State<ClaudeFixScreen> {
  Assistant get assistant => widget.assistant;
  String get name => assistant.label;
  final _repo = TextEditingController();
  ClaudeFixSetup? _s;
  String? _problem;

  @override
  void initState() {
    super.initState();
    ClaudeFixer.of(assistant).setupFor(widget.seed).then((s) {
      if (!mounted) return;
      setState(() => _s = s);
      _repo.text = s.repo;
    });
  }

  @override
  void dispose() {
    _repo.dispose();
    super.dispose();
  }

  Future<void> _keep(ClaudeFixSetup s) async {
    await ClaudeFixer.of(assistant).keep(widget.seed, s);
    if (mounted) setState(() => _s = s);
  }

  Future<void> _saveRepo() async {
    final s = _s;
    if (s == null) return;
    final why = await ClaudeFixer.of(assistant).checkRepo(_repo.text);
    if (!mounted) return;
    setState(() => _problem = why);
    if (why == null) {
      await _keep(s.copyWith(repo: _repo.text.trim()));
      if (mounted) toast(context, 'Fixes are made in that folder');
    }
  }

  String _dollars(double d) => '\$${d.toStringAsFixed(0)}';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = Circles.instance.bySeed(widget.seed);
    final s = _s ?? ClaudeFixSetup(on: !assistant.isCodex);
    final pad = EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom);
    final spaces = c == null ? const <CircleSpace>[] : [for (final x in c.spaces) if (x.kind == SpaceKind.text) x];
    final space = spaces.where((x) => x.seed == s.space).firstOrNull;
    return GhostPage(
      title: 'Fixes from chat',
      loadingLabel: c != null && _s == null ? 'Loading settings…' : null,
      body: c == null
          ? const SizedBox.shrink()
          : SettingsPaneScope(
              finder: SettingsFinder(),
              child: ListView(padding: pad, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: [
                SettingsCallout(
                  icon: AppIcon(Lucide.info, size: 18),
                  child: Text(assistant.isCodex
                      ? 'Use @Codex fix in ${space == null ? c.name : '#${space.name}'} to edit Uplink in a separate worktree. The owner and allowed devices can also stop, land and release changes. Commands run on this computer and use the circle’s OpenAI key.'
                      : 'Write @Claude fix and what\'s wrong in ${space == null ? 'any of ${c.name}\'s spaces' : '#${space.name}'}, or answer a bug report with it. Claude Code works on this computer, in a worktree of Uplink\'s code of its own on a new branch, and says in the chat what it changed. It can edit files, run flutter, dart and git, and commit; it can\'t push. Only you, as ${c.name}\'s owner, and the devices you allow below can ask, and only while the app is open here. It uses Claude Code as it is signed in on this computer.'),
                ),
                SizedBox(height: t.space(4)),
                PaneSection(title: 'Fixes', children: [
                  SettingRow(
                    key: ValueKey('${assistant.name}-fix-on'),
                    icon: AppIcon(Lucide.gitBranch, size: 18),
                    label: 'Take fixes from chat',
                    control: GlacierSwitch(checked: s.on, ariaLabel: 'Take fixes from chat', onCheckedChange: (v) => _keep(s.copyWith(on: v))),
                  ),
                  SettingRow(
                    key: ValueKey('${assistant.name}-fix-space'),
                    icon: AppIcon(Lucide.hash, size: 18),
                    label: 'Asked for in',
                    value: Text(space == null ? 'Any space'.t : '#${space.name}'),
                    onPress: () => showChoices(context, title: 'Fixes are asked for in', choices: [
                      Choice('Any space', s.space.isEmpty ? Lucide.check : Lucide.hash, () => _keep(s.copyWith(space: ''))),
                      for (final x in spaces) Choice('#${x.name}', x.seed == s.space ? Lucide.check : Lucide.hash, () => _keep(s.copyWith(space: x.seed))),
                    ]),
                  ),
                  SettingRow(
                    key: ValueKey('${assistant.name}-fix-budget'),
                    icon: AppIcon(Lucide.gauge, size: 18),
                    label: 'Most a fix may spend',
                    value: Text(_dollars(s.budget)),
                    onPress: () => showChoices(context, title: 'Most one fix may spend', choices: [
                      for (final b in ClaudeFixSetup.budgets) Choice(_dollars(b), b == s.budget ? Lucide.check : Lucide.gauge, () => _keep(s.copyWith(budget: b))),
                    ]),
                  ),
                ]),
                // Your own other devices, allowed by hand: whoever asked and was refused is offered here.
                if (s.allowed.isNotEmpty || s.asked.keys.any((id) => !s.allowed.contains(id))) ...[
                  SizedBox(height: t.space(5)),
                  PaneSection(
                    title: 'Devices that can ask',
                    description: assistant.isCodex ? const Tr('Only allow devices you own. Codex runs commands on this computer.') : const Tr('Besides this computer and the circle\'s owner. Allow only your own devices: what Claude does here runs on this computer.'),
                    children: [
                      for (final id in {...s.allowed, ...s.asked.keys})
                        SettingRow(
                          key: ValueKey('${assistant.name}-fix-device-$id'),
                          icon: AppIcon(Lucide.users, size: 18),
                          label: s.asked[id] ?? 'A device',
                          hint: Text(id.length > 12 ? '${id.substring(0, 12)}…' : id),
                          control: GlacierSwitch(
                            checked: s.allowed.contains(id),
                            ariaLabel: 'Let ${s.asked[id] ?? 'this device'} ask for fixes',
                            onCheckedChange: (v) async {
                              await ClaudeFixer.of(assistant).allow(widget.seed, id, on: v);
                              final now = await ClaudeFixer.of(assistant).setupFor(widget.seed);
                              if (mounted) setState(() => _s = now);
                            },
                          ),
                        ),
                    ],
                  ),
                ],
                SizedBox(height: t.space(5)),
                PaneSection(
                  title: 'Uplink\'s code',
                  description: assistant.isCodex ? const Tr('Leave empty to find or clone Uplink automatically. Codex uses a separate worktree under .codex/worktrees.') : const Tr('Empty, Claude finds your checkout of Uplink by itself, or gets Uplink\'s code from GitHub. Each fix is a new worktree under its .claude/worktrees folder.'),
                  children: [
                    SettingRowBox(
                      child: BoneWhole(
                        child: GlacierInput(
                          key: ValueKey('${assistant.name}-fix-repo'),
                          controller: _repo,
                          placeholder: '/Users/you/Development/Uplink'.t,
                          ariaLabel: 'The folder of Uplink\'s code',
                          autoCorrect: false,
                          autoCapitalize: TextCapitalization.none,
                          size: GlacierFieldSize.md,
                          onChange: (_) => setState(() {}),
                          onSubmitted: (_) => _saveRepo(),
                        ),
                      ),
                    ),
                    SettingRow(
                      key: ValueKey('${assistant.name}-fix-repo-save'),
                      icon: AppIcon(Lucide.check, size: 18),
                      label: 'Use this folder',
                      disabled: _repo.text.trim().isEmpty || _repo.text.trim() == s.repo,
                      onPress: _saveRepo,
                    ),
                  ],
                ),
                if (_problem != null)
                  Padding(
                    padding: EdgeInsets.only(top: t.space(3)),
                    child: Text(_problem!, key: ValueKey('${assistant.name}-fix-problem'), style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.4)),
                  ),
              ]),
            ),
    );
  }
}
