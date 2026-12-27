import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/souls/souls_send.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/people/souls_send.dart';

/// Supply the test's stand-in transport or wallet at the screen boundary.
SendSoulsScreen testGiftScreen({
  required String to,
  required String name,
  required Future<bool> Function(String words) write,
  String? Function()? wallet,
  SoulsApi? api,
  SoulsReceipts? receipts,
  StardustV2? stardust,
}) {
  String? id;
  int? amount;
  return SendSoulsScreen(
    to: to,
    name: name,
    write: write,
    wallet: wallet,
    onChain: () => stardust?.on ?? false,
    transfer: (shown, note) async {
      if (amount != shown.count) id = null;
      amount = shown.count;
      final token = id ??= SoulsCard.newId();
      if (!shown.chain) {
        try {
          final result = await sendSoulsCard(api: api!, to: to, souls: shown.count, id: token, note: note, write: (_) async => false, receipts: receipts);
          Me.instance.soulsNow(result.n);
          return (words: result.card.words, finalised: true);
        } on SoulsSendError catch (e) {
          if (e.code == 'unreachable') throw SoulsSendError(e.code, '${e.message} Send again: nothing is sent twice.');
          if (e.code != 'chain') {
            id = null;
            rethrow;
          }
        }
      }
      try {
        final result = await stardust!.send(to, shown.count, token, wallet: shown.wallet);
        final card = SoulsCard(souls: shown.count, id: token, note: SoulsCard.tidyNote(note));
        return (words: card.words, finalised: result.done);
      } on StardustSpendError catch (e) {
        if (e.code != 'unreachable') id = null;
        rethrow;
      }
    },
  );
}

/// Sends [souls] to the friend whose Uplink id is [to], then writes the card into the conversation with [write] (true
/// where the message went). The souls first: a card is only ever written for a receipt the relay gave. Where the
/// relay's answer is lost on the way it is asked once more under the same [id], which can't send twice.
///
/// Throws a [SoulsSendError] where no souls were sent (or, unreachable twice over, where that can't be known: asking
/// again with the same [id] is safe). `written` is false where the souls went and the card's message didn't.
Future<({SoulsCard card, SoulsReceipt receipt, int n, bool written})> sendSoulsCard({
  required SoulsApi api,
  required String to,
  required int souls,
  required String id,
  String note = '',
  required Future<bool> Function(String words) write,
  SoulsReceipts? receipts,
}) async {
  ({SoulsReceipt receipt, int n}) sent;
  try {
    sent = await api.send(to: to, souls: souls, id: id);
  } on SoulsSendError catch (e) {
    if (e.code != 'unreachable') rethrow;
    sent = await api.send(to: to, souls: souls, id: id);
  }
  // The relay already confirmed the transfer. A local cache write must
  // not turn it into a failed payment. The card can fetch its receipt.
  try {
    (receipts ?? SoulsReceipts.instance).keep(sent.receipt);
  } catch (_) {}
  final card = SoulsCard(souls: souls, id: id, note: SoulsCard.tidyNote(note));
  var written = false;
  try {
    written = await write(card.words);
  } catch (_) {}
  return (card: card, receipt: sent.receipt, n: sent.n, written: written);
}
