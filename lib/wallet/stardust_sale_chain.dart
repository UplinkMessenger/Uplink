part of 'username_chain.dart';

/// Use the existing two-node Monad transport. Only public contract and
/// finalized block metadata can go directly to a node. All wallet-specific
/// queries, gas estimation, broadcasts and receipt lookups use the relay.
extension StardustSaleNetwork on UsernameChain {
  Future<({NameBlock head, String hash})> _saleBlock(core.StardustSale pin) async {
    final head = await _finalized();
    final hash = await _runtimeHash(head, pin.sale);
    UsernameChain._require(hash == pin.codeHash);
    return (head: head, hash: hash);
  }

  Future<int> saleRate(String buyer) async {
    final pin = core.stardustSale()!;
    final reads = core.stardustSaleReads(buyer, '1')!;
    final block = await _saleBlock(pin);
    final terms = await Future.wait([
      _read(block.head, reads.rate, target: pin.sale),
      _read(block.head, reads.available, target: pin.sale),
      _read(block.head, reads.pilotRecipient, target: pin.sale),
    ]);
    _fresh(block.head);
    if (!core.stardustSaleOpen(recipient: terms[2], rate: terms[0], available: terms[1])) throw SaleProblem.inactive;
    return core.stardustSaleRate(terms[0])!;
  }

  Future<core.StardustSaleSnapshot> saleSnapshot(String buyer, String typed, {int? deadline}) async {
    final pin = core.stardustSale()!;
    final reads = core.stardustSaleReads(buyer, typed);
    if (reads == null) throw SaleProblem.invalid;
    final block = await _saleBlock(pin);
    final head = block.head;
    final terms = await Future.wait([
      _read(head, reads.rate, target: pin.sale),
      _read(head, reads.available, target: pin.sale),
      _read(head, reads.balance, target: pin.usdc, relay: true),
      _read(head, reads.allowance, target: pin.usdc, relay: true),
      _read(head, reads.pilotRecipient, target: pin.sale),
    ]);
    if (!core.stardustSaleOpen(recipient: terms[4], rate: terms[0], available: terms[1])) throw SaleProblem.inactive;
    final rate = core.stardustSaleRate(terms[0])!;
    final price = core.stardustSalePreview(typed, rate);
    if (price == null) throw SaleProblem.invalid;
    if (core.stardustSaleInventory(terms[1])! < price.stardust) throw SaleProblem.stock;
    if (!core.stardustSaleFunds(terms[2], typed)) throw SaleProblem.funds;
    final quote = await _read(head, reads.quote, target: pin.sale);
    _fresh(head);
    return (
      buyer: buyer,
      chain: pin.chain,
      typed: typed,
      rate: terms[0],
      pilotRecipient: terms[4],
      available: terms[1],
      balance: terms[2],
      allowance: terms[3],
      quote: quote,
      codeHash: block.hash,
      now: _now(),
      deadline: deadline ?? head.time + 300,
    );
  }

  Future<core.BatchFees> saleFees(core.StardustSaleOrder order) async {
    final pin = core.stardustSale()!;
    UsernameChain._require(order.to == (order.action == 'buy' ? pin.sale : pin.usdc));
    final fees = await _fees(order.buyer, order.to, order.data, '0');
    return (gas: fees.gas.toString(), most: fees.maxFee.toString(), tip: fees.tip.toString(), nonce: fees.nonce.toString());
  }

  /// Null until both nodes confirm inclusion in the same finalized block.
  /// A receipt marked successful still needs the exact USDC and SDUST logs.
  Future<bool?> saleConfirmed(core.StardustSaleOrder order, String hash) async {
    final receipts = await _confirmed(hash, order.buyer, order.to.toLowerCase(), null);
    if (receipts == null) return null;
    final status = receipts.map((r) => r['status']).toSet().single;
    if (status == '0x0') return false;
    UsernameChain._require(status == '0x1' && receipts.every((r) => core.stardustSaleReceipt(order: order, hash: hash, receipt: jsonEncode(r))));
    return true;
  }
}

enum SaleProblem implements Exception { invalid, stock, funds, inactive }
