import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

/// A request exists in memory only. The native queue owns this object. The
/// plugin receives immutable snapshots and cannot report its own success.
final class UsernameRegistrationReview {
  UsernameRegistrationReview._(this.plan, this._grant) : _states = {for (final name in plan.names) name: UsernameRegistrationState.queued};

  final UsernameRegistrationPlan plan;
  final bool Function() _grant;
  final _ticket = core.apiToken('');
  final _age = Stopwatch()..start();
  final Map<String, UsernameRegistrationState> _states;
  bool _revoked = false;
  bool _closed = false;
  bool get _valid {
    if (_age.elapsed >= const Duration(hours: 1)) _revoked = true;
    revalidate();
    return !_revoked;
  }

  bool get active => !_closed && _valid;
  void revalidate() {
    if (!_grant()) _revoked = true;
  }

  void update(String name, UsernameRegistrationState state) {
    if (!active) return;
    final previous = _states[name];
    if (previous == null || previous == UsernameRegistrationState.registered || previous == UsernameRegistrationState.skipped) return;
    if (previous == UsernameRegistrationState.pending && state != UsernameRegistrationState.registered) return;
    _states[name] = state;
  }

  UsernameRegistrationProgress get _snapshot => UsernameRegistrationProgress(ticket: _ticket, closed: _closed, states: _states);
}

/// Bind one instance to a reviewed integration. [bind] captures the exact
/// signed-in identity and grant generation. Recheck it all the way to signing.
final class UsernameRegistrationHost implements UsernameRegistrations {
  UsernameRegistrationHost({required this.bind, required this.present});

  final bool Function()? Function() bind;
  final Future<void> Function(UsernameRegistrationReview review) present;
  UsernameRegistrationReview? _latest;
  static UsernameRegistrationReview? _showing;

  UsernameRegistrationPlan _plan(List<String> names) {
    final batch = names.isEmpty || names.length > 32 || names.any((name) => name.length > 128) ? null : core.collectibleRegistration(names);
    if (batch == null || batch.names.isEmpty || batch.rejected.isNotEmpty) {
      throw ArgumentError('Expected 1–32 valid, unprotected usernames, one per entry.');
    }
    return UsernameRegistrationPlan(names: batch.names, duplicates: batch.duplicates, totalWei: BigInt.parse(batch.total.units));
  }

  @override
  Future<UsernameRegistrationPlan?> prepare(List<String> names) async => bind()?.call() == true ? _plan(names) : null;

  @override
  Future<UsernameRegistrationProgress?> register(List<String> names) async {
    final grant = bind();
    if (grant == null || !grant() || _showing?.active == true) return null;
    final review = UsernameRegistrationReview._(_plan(names), grant);
    _showing = review;
    void close() {
      review._closed = true;
      if (identical(_showing, review)) _showing = null;
    }

    try {
      unawaited(present(review).then<void>((_) => close(), onError: (Object _) => close()));
    } catch (_) {
      close();
      return null;
    }
    if (!review.active) return null;
    _latest = review;
    return review._snapshot;
  }

  @override
  Future<UsernameRegistrationProgress?> progress(String ticket) async {
    final review = _latest;
    if (review == null || review._ticket != ticket || !review._valid) return null;
    return review._snapshot;
  }
}
