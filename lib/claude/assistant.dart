/// A provider owns a separate chat, task log, set of keys and circle identity.
/// The original Claude identifiers are also the on-disk and wire format.
enum Assistant {
  claude('Claude', 'Anthropic', 'console.anthropic.com', 'amber'),
  codex('Codex', 'OpenAI', 'platform.openai.com', 'blue');

  const Assistant(this.label, this.company, this.console, this.hue);
  final String label, company, console, hue;

  bool get isCodex => this == codex;
  String get keyLabel => '$company API key';
  String get keyHint => isCodex ? 'sk-proj-…' : 'sk-ant-…';
  String get environmentKey => isCodex ? 'OPENAI_API_KEY' : 'ANTHROPIC_API_KEY';
  bool accepts(String key) =>
      isCodex ? !key.startsWith('sk-ant-') && RegExp(r'^sk-[A-Za-z0-9_-]{16,}$').hasMatch(key) : RegExp(r'^sk-ant-[A-Za-z0-9_-]{16,}$').hasMatch(key);

  static const claudeModels = ['fable', 'opus', 'sonnet', 'haiku'];
  static const claudeEfforts = ['low', 'medium', 'high', 'xhigh', 'max'];
  static const codexModels = {'gpt-5.5': 'GPT-5.5', 'gpt-5.4': 'GPT-5.4', 'gpt-5.4-mini': '5.4 mini'};
  List<String> get models => isCodex ? codexModels.keys.toList() : claudeModels;
  List<String> get efforts => isCodex ? const ['low', 'medium', 'high', 'xhigh'] : claudeEfforts;
  String get defaultModel => isCodex ? codexModels.keys.first : 'opus';
}
