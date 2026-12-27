import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/inbox.dart';
import '../../kit/settings_type.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart' show inboxMark;

/// Send a query to one explicitly chosen network. Results stay separate from
/// the local list, so a namesake cannot inherit a saved contact's routes.
class PeopleLookup extends StatefulWidget {
  const PeopleLookup({super.key, required this.query, this.filter = 'all', required this.open});
  final String query, filter;
  final ValueChanged<InboxContact> open;

  @override
  State<PeopleLookup> createState() => _PeopleLookupState();
}

class _PeopleLookupState extends State<PeopleLookup> {
  int _generation = 0;
  String? _busy, _feedback;

  @override
  void didUpdateWidget(PeopleLookup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query || widget.filter != oldWidget.filter) {
      _generation++;
      _busy = _feedback = null;
    }
  }

  bool _current(InboxNetwork network, String? account, int generation, String? scope) =>
      mounted &&
      core.contactCurrent(
        generation: generation,
        current: _generation,
        ready: network.state == InboxState.ready,
        sameNetwork: identical(Inbox.instance.named(network.id), network),
        sameAccount: account == network.account,
        scope: scope,
        scopes: network.lookupScopes.keys.toList(),
      );

  /// A menu may outlive the account or workspace that offered this search.
  VoidCallback _choose(InboxNetwork network, {String? scope}) {
    final generation = _generation;
    final account = network.account;
    return () {
      if (_current(network, account, generation, scope)) unawaited(_lookup(network, scope: scope));
    };
  }

  Future<void> _lookup(InboxNetwork network, {String? scope}) async {
    if (!mounted || !core.screenLookupReady(_busy != null, network.state == InboxState.ready)) return;
    final q = core.screenForm(text: widget.query, busy: false, allowEmpty: true)!;
    if (!network.acceptsLookup(q)) {
      setState(() => _feedback = '${network.name} · ${network.lookupHint}');
      return;
    }
    final scopes = network.lookupScopes;
    if (core.screenLookupScopes(scope != null, scopes.isNotEmpty)) {
      unawaited(
        showChoices(
          context,
          title: network.id == 'discord' ? 'Choose a server' : 'Choose a workspace',
          choices: [
            for (final e in scopes.entries)
              Choice(e.value, Lucide.search, _choose(network, scope: e.key)),
          ],
        ),
      );
      return;
    }
    final generation = ++_generation;
    final account = network.account;
    bool current() => _current(network, account, generation, scope);
    setState(() {
      _busy = network.name;
      _feedback = null;
    });
    try {
      final matches = await network.lookupPeople(q, scope: scope).timeout(Duration(seconds: core.screenProfileTimeout(true)));
      if (!mounted || !current()) return;
      final hidden = network.hiddenFromDirectory;
      final indices = core.contactResults(
        network: network.id,
        found: [for (final c in matches) (network: c.network, id: c.id, workspace: c.workspace)],
        hidden: hidden.toList(),
      );
      final people = [for (final i in indices) matches[i]];
      if (people.isEmpty) {
        setState(() => _feedback = 'No matches on ${network.name}');
        return;
      }
      void open(InboxContact c) {
        if (!current() || !core.contactOpen(network: network.id, id: c.id, hidden: network.hiddenFromDirectory.contains(c.id), confirmed: true)) return;
        if (!core.contactOpen(network: network.id, id: c.id, hidden: false, confirmed: false)) {
          showChoices(
            context,
            title: 'Invite ${c.id} to a private Matrix chat?',
            choices: [
              Choice('Send invitation', Lucide.userPlus, () {
                if (current() && core.contactOpen(network: network.id, id: c.id, hidden: network.hiddenFromDirectory.contains(c.id), confirmed: true)) widget.open(c);
              }),
              Choice('Cancel', Lucide.x, () {}),
            ],
          );
          return;
        }
        widget.open(c);
      }

      unawaited(
        showChoices(
          context,
          title: '${network.name} · ${people.length} found',
          choices: [
            for (final c in people)
              Choice(
                c.name,
                Lucide.messageSquare,
                () => open(c),
                mark: inboxMark(network, size: 22, badge: true),
                hint: [c.handle ?? c.number ?? c.id, ?c.workspaceName].join(' · '),
              ),
          ],
        ),
      );
    } on LookupPermission catch (e) {
      if (current()) setState(() => _feedback = e.message);
    } catch (_) {
      if (current()) setState(() => _feedback = 'Couldn’t search ${network.name}. Try again or check the connection.');
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = Inbox.instance.ready;
    final choices = core.screenDirectory(
      query: widget.query, filter: widget.filter, services: [for (final n in ready) (id: n.id, lookup: n.lookupHint != null)],
    );
    final networks = [for (final i in choices) ready[i]];
    if (networks.isEmpty) return const SizedBox.shrink();
    final only = networks.length == 1 ? networks.single : null;
    final t = context.tokens;
    final title = _busy != null
        ? 'Searching $_busy…'
        : only == null
        ? 'Search beyond contacts'
        : 'Search on ${only.name}';
    final hint = only == null ? 'Choose which network receives your search' : only.lookupHint;
    final detailStyle = pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'));
    void choose() {
      showChoices(
        context,
        title: 'Search on one network',
        choices: [
          for (final n in networks)
            Choice(
              n.name,
              Lucide.search,
              _choose(n),
              hint: n.lookupHint,
              mark: inboxMark(n, size: 22, badge: true),
            ),
        ],
      );
    }

    return GlacierPressable(
      key: const ValueKey('search-beyond-contacts'),
      semanticLabel: title,
      onPressed: _busy != null ? null : only == null ? choose : _choose(only),
      builder: (context, state) => Container(
        margin: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
        padding: EdgeInsets.all(t.space(3)),
        decoration: BoxDecoration(
          color: t.color(state.pressed || state.focused ? 'app-paper-3' : 'app-paper-2'),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          spacing: t.space(3),
          children: [
            if (_busy != null)
              SizedBox.square(dimension: only == null ? 18 : 22, child: const Center(child: GhostSpinner(size: 18)))
            else if (only != null)
              inboxMark(only, size: 22, badge: true)
            else
              AppIcon(Lucide.search, size: 18, color: t.color('app-ink')),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
                  if (_feedback case final feedback?)
                    Stack(children: [
                      // A short result still occupies the original hint's lines.
                      if (hint != null) Opacity(opacity: 0, child: Text(hint, style: detailStyle)),
                      Text(feedback, style: detailStyle),
                    ])
                  else if (hint != null)
                    bonedWhile(_busy != null, Text(hint, style: detailStyle)),
                ],
              ),
            ),
            AppIcon(Lucide.chevronRight, size: 16, color: t.color('app-ink-2')),
          ],
        ),
      ),
    );
  }
}
