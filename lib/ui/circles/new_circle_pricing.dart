part of 'circle_paid.dart';

/// Prices belong to the signed record. Keep the same pass, circle and recipient
/// wallet throughout creation, including a retry after a manifest write failed.
class NewCirclePricing {
  String? get wallet => Wallet.instance.own?.address;
  bool _submitted = false;
  WalletError? _unknown;

  Future<Circle> confirm(BuildContext context, Circle circle, CirclePay terms, String address) async {
    final circles = Circles.instance;
    Circle? here() => circles.bySeed(circle.seed);
    bool current() {
      final latest = here()?.manifest;
      return latest != null &&
          latest.isSigned &&
          !latest.asksPay &&
          paidCirclesHere &&
          latest.ownerId == circle.manifest.ownerId &&
          core.passCurrent(member: latest.ownerId, wallet: address, nowMember: circles.signer?.id, nowWallet: wallet);
    }

    void check() {
      if (!current() || !context.mounted || terms.owner.toLowerCase() != address.toLowerCase()) {
        throw WalletError('Access changed. Review the current terms.'.t);
      }
    }

    if (_unknown case final error?) throw error;
    check();
    if (!_submitted) {
      try {
        await circles.paid.setTerms(terms, (quote) => _approveCircleCall(context, quote, circle.name, current), free: false);
      } on WalletError catch (error) {
        // An indeterminate broadcast cannot safely be repeated on a retry.
        if (error.unsure) _unknown = error;
        rethrow;
      }
      _submitted = true;
    }
    check();
    await circles.setPay(circle, terms);
    final updated = here();
    if (updated == null ||
        !updated.manifest.isSigned ||
        updated.manifest.pay == null ||
        core.passTerms(updated.manifest.pay!.text) != core.passTerms(terms.text) ||
        wallet != address ||
        circles.signer?.id != circle.manifest.ownerId) {
      throw WalletError('Access changed. Review the current terms.'.t);
    }
    return updated;
  }
}
