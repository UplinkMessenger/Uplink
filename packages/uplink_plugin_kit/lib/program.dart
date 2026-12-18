/// The portable instruction set. Programs are straight-line expressions with
/// no calls, jumps or handles into the host. Every expression is type checked
/// before installation. Each instruction consumes bounded scalar values.
library;

import 'format.dart';

enum ValueType {
  text,
  integer,
  flag;

  static ValueType of(Object value) => switch (value) {
    String() => text,
    int() => integer,
    bool() => flag,
    _ => throw const FormatException('Use text, a whole number or a boolean.'),
  };
}

typedef _Step = ({String op, Object? argument});

class PluginProgram {
  const PluginProgram._(this._steps, this.type);
  final List<_Step> _steps;
  final ValueType type;
  static const maxSteps = 64;
  static const maxText = 2000;
  static const maxNumber = 90000000; // products fit in a JS safe integer
  Iterable<String> get reads => _steps.where((s) => s.op == 'read').map((s) => s.argument as String);

  /// Each primitive pushes a literal. An instruction is [opcode] or
  /// ["read", name]. Reject even unreachable or malformed instructions.
  factory PluginProgram.compile(Object? code, Map<String, ValueType> bindings) {
    if (code is! List || code.isEmpty || code.length > maxSteps) {
      throw const FormatException('Use 1 to 64 instructions.');
    }
    final steps = <_Step>[];
    final stack = <ValueType>[];
    const text = ValueType.text, number = ValueType.integer, flag = ValueType.flag;
    for (final (index, token) in code.indexed) {
      Never bad(String message) => throw FormatException('Instruction ${index + 1}. $message');
      ValueType pop([ValueType? want]) {
        if (stack.isEmpty) bad('Missing operand.');
        final got = stack.removeLast();
        if (want != null && got != want) bad('Expected ${want.name}, found ${got.name}.');
        return got;
      }

      if (token is! List) {
        if (token is String) {
          if (token.length > 200 || !packTextOk('x${token}x')) bad('Use up to 200 printable characters.');
        } else if (token is int) {
          if (token < -maxNumber || token > maxNumber) bad('Number outside the supported range.');
        } else if (token is! bool) {
          bad('Invalid literal.');
        }
        stack.add(ValueType.of(token as Object));
        steps.add((op: 'literal', argument: token));
        continue;
      }
      if (token case ['read', String name]) {
        stack.add(bindings[name] ?? bad('Unknown input "$name".'));
        steps.add((op: 'read', argument: name));
        continue;
      }
      if (token.length != 1 || token.first is! String) bad('Invalid instruction.');
      final op = token.first as String;
      switch (op) {
        case 'upper' || 'lower' || 'trim':
          pop(text);
          stack.add(text);
        case 'length' || 'number':
          pop(text);
          stack.add(number);
        case 'text':
          pop();
          stack.add(text);
        case 'contains' || 'starts' || 'concat':
          pop(text);
          pop(text);
          stack.add(op == 'concat' ? text : flag);
        case 'add' || 'sub' || 'mul' || 'div' || 'mod' || 'gt' || 'lt':
          pop(number);
          pop(number);
          stack.add(op == 'gt' || op == 'lt' ? flag : number);
        case 'eq':
          pop(pop());
          stack.add(flag);
        case 'and' || 'or':
          pop(flag);
          pop(flag);
          stack.add(flag);
        case 'not':
          pop(flag);
          stack.add(flag);
        case 'if':
          final branch = pop();
          pop(branch);
          pop(flag);
          stack.add(branch);
        default:
          bad('Unknown instruction "$op".');
      }
      steps.add((op: op, argument: null));
    }
    if (stack.length != 1) throw const FormatException('Leave exactly one result.');
    return PluginProgram._(List.unmodifiable(steps), stack.single);
  }

  /// Saturating arithmetic, truncating division. Invalid integers and zero
  /// divisors yield zero so partially edited fields always have a result.
  Object run(Map<String, Object> inputs) {
    final stack = <Object>[];
    T pop<T>() => stack.removeLast() as T;
    for (final (:op, :argument) in _steps) {
      final Object result;
      switch (op) {
        case 'literal':
          result = argument!;
        case 'read':
          result = inputs[argument] ?? (throw ArgumentError('Missing input "$argument".'));
        case 'if':
          final no = pop<Object>(), yes = pop<Object>();
          result = pop<bool>() ? yes : no;
        case 'not':
          result = !pop<bool>();
        case 'text':
          result = pop<Object>().toString();
        case 'upper':
          result = pop<String>().toUpperCase();
        case 'lower':
          result = pop<String>().toLowerCase();
        case 'trim':
          result = pop<String>().trim();
        case 'length':
          result = pop<String>().runes.length;
        case 'number':
          result = int.tryParse(pop<String>().trim(), radix: 10) ?? 0;
        case 'eq':
          result = pop<Object>() == pop<Object>();
        case 'and' || 'or':
          final b = pop<bool>(), a = pop<bool>();
          result = op == 'and' ? a && b : a || b;
        case 'contains' || 'starts' || 'concat':
          final b = pop<String>(), a = pop<String>();
          result = switch (op) {
            'contains' => a.contains(b),
            'starts' => a.startsWith(b),
            _ => a + b,
          };
        default:
          final b = pop<int>(), a = pop<int>();
          result = switch (op) {
            'add' => a + b,
            'sub' => a - b,
            'mul' => a * b,
            'div' => b == 0 ? 0 : a ~/ b,
            'mod' => b == 0 ? 0 : a % b,
            'lt' => a < b,
            'gt' => a > b,
            _ => throw StateError('Invalid compiled instruction'),
          };
      }
      stack.add(switch (result) {
        int n => n.clamp(-maxNumber, maxNumber),
        String s when s.length > maxText => s.substring(0, (s.codeUnitAt(maxText - 1) & 0xfc00) == 0xd800 ? maxText - 1 : maxText),
        _ => result,
      });
    }
    return stack.single;
  }
}
