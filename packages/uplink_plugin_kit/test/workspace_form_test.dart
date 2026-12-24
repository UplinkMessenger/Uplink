// Message forms in plugins: answers go in as plain text, so an answer can neither mention everyone nor add a field.
import 'package:test/test.dart';
import 'package:uplink_plugin_kit/manifest.dart';

void main() {
  Map<String, dynamic> draft() => {
    'format': 'ghost-plugin/2',
    'permissions': ['write'],
    'rules': {
      'form': <String, dynamic>{
        'fields': [
          {
            'id': 'when',
            'label': 'Time',
            'kind': 'choice',
            'choices': ['Today', 'Later'],
          },
          {'id': 'note', 'label': 'Note', 'kind': 'text', 'required': false},
        ],
        'template': '{when} {note}',
      },
    },
  };

  test('form substitution is literal and constrained to the declared fields', () {
    final form = PackForm.parse(draft());
    expect(form.render({'when': 'Later'}), 'Later');
    expect(form.render({'when': 'Today', 'note': '@all {when}'}), 'Today ＠all {when}');
    expect(() => form.render({'when': 'Not listed'}), throwsFormatException);
    expect(() => form.render({'when': 'Today', 'note': 'a\nb'}), throwsFormatException);
    expect(() => form.render({'when': 'Today', 'note': 'x' * 241}), throwsFormatException);
  });

  test('unknown rules, links, extra permissions and mismatched placeholders are rejected', () {
    for (final invalid in [
      draft()..['links'] = [],
      draft()..['permissions'] = ['write', 'move'],
      draft()..['rules'] = {'form': {}, 'incoming': []},
      draft()..['rules']['form']['template'] = '{note} {history}',
      draft()..['rules']['form']['template'] = '{when} {when}',
    ]) {
      expect(() => PackForm.parse(invalid), throwsFormatException);
    }
  });
}
