import 'package:uplink_core/uplink_core.dart' as core;

/// A provider owns a separate chat, task log, set of keys and circle identity.
/// The original Claude identifiers are also the on-disk and wire format.
enum Assistant {
  claude('Claude', 'Anthropic', 'console.anthropic.com', 'amber'),
  codex('Codex', 'OpenAI', 'platform.openai.com', 'blue'),
  local('Local AI', 'Ollama', 'ollama.com', 'green');

  static const hosted = [claude, codex];
  bool get isLocal => this == local;

  const Assistant(this.label, this.company, this.console, this.hue);
  final String label, company, console, hue;

  bool get isCodex => this == codex;
  String get keyLabel => '$company API key';
  String get keyHint => isCodex ? 'sk-proj-…' : 'sk-ant-…';
  String get environmentKey => isCodex ? 'OPENAI_API_KEY' : 'ANTHROPIC_API_KEY';
  core.Assistant get who => core.Assistant.values.byName(name);
  bool accepts(String key) => core.assistantAccepts(who, key);

  static final _keys = <Assistant, core.DeskKeys>{};
  core.DeskKeys get keys => _keys.putIfAbsent(this, () => core.assistantKeys(who));

  static final _options = <Assistant, core.AssistantOptions>{};
  core.AssistantOptions get options => _options.putIfAbsent(this,
      () => core.assistantOptions(who: who, settings: '{}', enabled: false, desktop: false));
  static List<String> get claudeModels => claude.options.models;
  static List<String> get claudeEfforts => claude.options.efforts;

  // Keep the default independent of display order so an upgrade never changes
  // the model used by an existing desk or circle without an explicit choice.
  static const codexDefault = 'gpt-5.5';
  static const codexModels = [
    (id: 'gpt-6.3-astra', name: 'GPT-6.3 Astra', blurb: 'Complex coding and design'),
    (id: 'gpt-6.2-sol', name: 'GPT-6.2 Sol', blurb: 'Everyday coding and debugging'),
    (id: 'gpt-6.1-terra', name: 'GPT-6.1 Terra', blurb: 'Screenshots and visual tasks'),
    (id: 'gpt-6-luna', name: 'GPT-6 Luna', blurb: 'Quick, low-cost tasks'),
    (id: codexDefault, name: 'GPT-5.5', blurb: 'Complex coding tasks'),
    (id: 'gpt-5.4', name: 'GPT-5.4', blurb: 'Everyday coding'),
    (id: 'gpt-5.4-mini', name: 'GPT-5.4 mini', blurb: 'Quick questions'),
  ];
  static final _codexNames = {for (final m in codexModels) m.id: m.name};
  static String? codexModelName(String id) => _codexNames[id];
  List<String> get models => options.models;
  List<String> get efforts => options.efforts;
  String get defaultModel => isLocal ? '' : isCodex ? codexDefault : 'opus';
}
