/// Claude in a circle, on the screen (lib/circles/claude.dart): its face and AI tag on its answers in a chat, its section
/// in Circle settings › Plugins, and the page its Anthropic key is given on.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../circles/claude.dart';
import '../../circles/claude_fix.dart';
import '../../claude/assistant.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../plugins/notion.dart' show NotionCircle, NotionPlugin;
import '../common/boned.dart';
import '../common/common.dart';
import '../common/assistant_badge.dart';

export '../common/assistant_badge.dart';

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
    final here = core.circleMayAnswer(
      config: AssistantCircle(assistant).reader(c), me: me, device: ClaudeHost.of(assistant).deviceNow, agents: true, key: key != null,
    );
    final access = core.screenAssistantAccess((
      read: _read, answerer: answerer, me: me, edit: edit, web: PlatformInfo.isWeb,
      here: here, computer: ClaudeFixer.canHere, owner: c.manifest.ownerId,
    ));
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
          value: access.read ? const BonedText('Ends in abcd', label: null) : Text(here ? 'Ends in ${ClaudeHost.endOf(key!)}' : (answerer != null ? 'Elsewhere' : (edit ? 'Add' : 'None'))),
          onPress: access.edit ? () => push<void>(context, (_) => ClaudeKeyScreen(seed: c.seed, assistant: assistant)) : null,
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
                        Choice(m.name, m.id == model.id ? Lucide.check : Lucide.brain, () async {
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
          if (access.fixes)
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
    final key = core.circleSecret(_key.text) ?? '';
    if (!core.screenAssistantSave(busy: _busy, forgetting: false, typed: key.isNotEmpty) || c == null) return;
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
                disabled: !core.screenAssistantSave(busy: _busy, forgetting: false, typed: core.circleSecret(_key.text) != null),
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
                disabled: core.spaceNonempty(_link.text) == null,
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
  final _repo = TextEditingController();
  ClaudeFixSetup? _s;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (_s != null) setState(() => _s = null);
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
    if (_s == null) return;
    final path = core.screenForm(text: _repo.text, busy: false, allowEmpty: true)!;
    final why = await ClaudeFixer.of(assistant).checkRepo(path);
    // The folder or other settings may have changed while checking the checkout.
    if (!mounted || _s?.available != true || core.screenForm(text: _repo.text, busy: false, allowEmpty: true)! != path) return;
    setState(() => _problem = why);
    if (why == null) {
      await _keep(_s!.copyWith(repo: path));
      if (mounted) toast(context, 'Fixes are made in that folder');
    }
  }

  String _dollars(double d) => '\$${d.toStringAsFixed(0)}';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = Circles.instance.bySeed(widget.seed);
    final s = _s ?? ClaudeFixSetup(on: core.circleFixSettings(assistant.who, '').on);
    final pad = EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom);
    final rooms = c?.spaces ?? const <CircleSpace>[];
    final page = core.screenFixPage(
      rooms: [for (final x in rooms) (seed: x.seed, kind: x.kind.name)], selected: s.space, allowed: s.allowed, asked: s.asked.keys.toList(),
    );
    final spaces = [for (final i in page.spaces) rooms[i]];
    final space = page.current == null ? null : rooms[page.current!];
    return GhostPage(
      title: 'Fixes from chat',
      loadingLabel: c != null && _s == null ? 'Loading settings…' : null,
      body: c == null
          ? const SizedBox.shrink()
          : SettingsPaneScope(
              finder: SettingsFinder(),
              child: ListView(padding: pad, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: !s.available ? [
                PaneSection(title: 'Unavailable', children: [
                  SettingRow(icon: const AppIcon(Lucide.refreshCw, size: 18), label: 'Try again', onPress: _load),
                ]),
              ] : [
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
                if (page.devices.isNotEmpty) ...[
                  SizedBox(height: t.space(5)),
                  PaneSection(
                    title: 'Devices that can ask',
                    description: assistant.isCodex ? const Tr('Only allow devices you own. Codex runs commands on this computer.') : const Tr('Besides this computer and the circle\'s owner. Allow only your own devices: what Claude does here runs on this computer.'),
                    children: [
                      for (final id in page.devices)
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
                      disabled: !core.screenFixFolder(_repo.text, s.repo),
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
