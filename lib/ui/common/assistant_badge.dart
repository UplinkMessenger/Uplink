import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_icons/svg_path.dart' show svgPath;

import '../../art/app_icon.dart';
import '../../claude/assistant.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../plugins/company_marks.g.dart';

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
