/// Who a sign-in code is from.
///
/// A code comes from a short number that says nothing ("28849"); the company is in its words. Two ways of finding
/// it, both on the phone and both from the text alone:
///
/// - [companyIn]: one of the companies this file knows ([companies]), by its name or another it goes by ("BofA",
///   "Amex"), written as a name is written (with a capital), or by its web address in the text ("@coinbase.com
///   #482913"). A known company has a colour of its own and a web address, which is what a logo is found by.
/// - [senderNameIn]: for any other, the name the text gives itself in the ways such texts are written ("Acme: your
///   code is…", "Your Acme verification code is…", "482913 is your Acme code"). A name only: nothing is known of
///   it, and nothing is ever looked up for a name read out of a text, which anyone can send.
library;

import 'package:uplink_core/uplink_core.dart' as core;

/// The app's own address: the company whose face is the app's ghost.
const ghostDomain = 'satellite.im';

/// One company that sends sign-in codes: what a code's row is named and drawn by.
class Company {
  const Company(this.name, this.domain, this.color, [this.also = const []]);

  /// What it is called.
  final String name;

  /// Its web address, without "www.": what its logo is found by, and how a link in a text is known for its.
  final String domain;

  /// Its own colour, as 0xRRGGBB.
  final int color;

  /// Other names it goes by in a text. One that begins `=` is matched letter for letter ("=X", "=UPS"): a short
  /// name that is also a word, or part of one.
  final List<String> also;
}

/// The companies known by name. Not every company: the ones a phone in the United States is most often sent a code
/// by. Anything else is named by [senderNameIn] where its text names it.
final List<Company> companies = List.unmodifiable([
  for (final item in core.codeCompanies()) Company(item.name, item.domain, item.colour, item.aliases),
]);

Company? companyIn(String text) {
  final index = core.codeCompany(text);
  return index == null ? null : companies[index];
}

String? senderNameIn(String text) => core.codeSender(text);
