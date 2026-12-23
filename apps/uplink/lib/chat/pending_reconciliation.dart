import '../sms.dart';

/// How long an unconfirmed text-only pending send stays visible before expiring.
const pendingTextExpiry = Duration(minutes: 2);

/// How long an unconfirmed pending send with attachments stays visible before expiring.
const pendingAttachmentExpiry = Duration(minutes: 5);

/// How far before a pending send's local timestamp a confirmed message may be dated.
const pendingClockSkew = Duration(minutes: 1);

/// Result of reconciling optimistic pending sends against a refreshed message list.
class PendingReconciliation {
  const PendingReconciliation({
    required this.remaining,
    required this.confirmedRows,
    required this.released,
  });

  static const empty = PendingReconciliation(
    remaining: [],
    confirmedRows: {},
    released: [],
  );

  /// Pending sends still awaiting confirmation, in their original newest-first order.
  final List<Message> remaining;

  /// Newly confirmed message keys mapped to the pending row key each replaces.
  final Map<String, String> confirmedRows;

  /// Confirmed or expired pending sends whose draft previews/parts can be released.
  final List<Message> released;
}

/// Reconciles optimistic [pending] sends (newest first) against [latest] messages
/// (newest first), using [previous] known messages and current time [now].
///
/// Only a newly arrived outgoing message not present in [previous] can confirm a
/// pending send. Matching runs oldest-first so identical sends retain distinct row
/// identities. Unconfirmed text expires after [pendingTextExpiry], and sends with
/// attachments after [pendingAttachmentExpiry].
PendingReconciliation reconcilePendingMessages({
  required Iterable<Message> previous,
  required List<Message> latest,
  required List<Message> pending,
  required DateTime now,
}) {
  if (pending.isEmpty) return PendingReconciliation.empty;
  final known = {for (final m in previous) m.key};
  final fresh = [
    for (final m in latest.reversed)
      if (m.outgoing && !known.contains(m.key)) m,
  ];
  final confirmedRows = <String, String>{};
  final released = <Message>[];
  final removed = <int>{};
  for (var i = pending.length - 1; i >= 0; i--) {
    final p = pending[i];
    final sent = fresh.where((m) =>
        m.body.trim() == p.body &&
        (p.attachments.isEmpty || m.attachments.isNotEmpty) &&
        !m.date.isBefore(p.date.subtract(pendingClockSkew))).firstOrNull;
    if (sent != null) {
      confirmedRows[sent.key] = p.key;
      fresh.remove(sent);
      removed.add(i);
      released.add(p);
    } else if (now.difference(p.date) > (p.attachments.isEmpty ? pendingTextExpiry : pendingAttachmentExpiry)) {
      removed.add(i);
      released.add(p);
    }
  }
  final remaining = [
    for (var i = 0; i < pending.length; i++)
      if (!removed.contains(i)) pending[i],
  ];
  return PendingReconciliation(
    remaining: remaining,
    confirmedRows: confirmedRows,
    released: released,
  );
}
