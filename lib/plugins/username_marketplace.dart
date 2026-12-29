/// Host adapter for a compiled Flutter integration. A portable tool never
/// receives an instance. The app binds these callbacks to one approved plugin,
/// account, wallet, network and registry generation.
library;

import 'package:uplink_plugin_sdk/username_marketplace.dart';

/// Per-session grants. The host can expose just public lookups.
enum UsernameScope { lookup, mine, review }

final class UsernameMarketplaceHost implements UsernameMarketplace {
  UsernameMarketplaceHost({
    required bool Function(UsernameScope) allowed,
    required Future<UsernameLookup?> Function(String) lookup,
    required Future<bool> Function() confirmShare,
    required Future<List<OwnedUsername>> Function() selectedNames,
    required Future<bool> Function(UsernameIntent) confirm,
    required Future<UsernameOutcome> Function(UsernameIntent, bool Function()) submit,
  }) : _allowed = allowed,
       _lookup = lookup,
       _confirmShare = confirmShare,
       _selectedNames = selectedNames,
       _confirm = confirm,
       _submit = submit;

  final bool Function(UsernameScope) _allowed;
  final Future<UsernameLookup?> Function(String) _lookup;
  final Future<bool> Function() _confirmShare;
  final Future<List<OwnedUsername>> Function() _selectedNames;
  final Future<bool> Function(UsernameIntent) _confirm;

  // The host must revalidate the exact terms and current grant immediately
  // before signing. It alone selects the recipient, including for gifts.
  final Future<UsernameOutcome> Function(UsernameIntent, bool Function()) _submit;
  bool _promptOpen = false;

  @override
  Future<UsernameLookup?> lookup(String name) async {
    if (!_allowed(UsernameScope.lookup)) return null;
    final result = await _lookup(name);
    return _allowed(UsernameScope.lookup) ? result : null;
  }

  @override
  Future<List<OwnedUsername>?> mine() async {
    bool allowed() => _allowed(UsernameScope.mine);
    if (_promptOpen || !allowed()) return null;
    _promptOpen = true;
    try {
      if (!await _confirmShare() || !allowed()) return null;
      final names = await _selectedNames();
      return allowed() ? List.unmodifiable(names) : null;
    } finally {
      _promptOpen = false;
    }
  }

  @override
  Future<UsernameOutcome> request(UsernameIntent intent) async {
    bool allowed() => _allowed(UsernameScope.review);
    if (_promptOpen || !allowed()) return UsernameOutcome.unavailable;
    _promptOpen = true;
    try {
      if (!await _confirm(intent)) return UsernameOutcome.declined;
      if (!allowed()) return UsernameOutcome.unavailable;
      final result = await _submit(intent, allowed);
      return allowed() ? result : UsernameOutcome.unavailable;
    } finally {
      _promptOpen = false;
    }
  }
}
