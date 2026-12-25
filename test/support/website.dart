// The website is a repository of its own. `make website` puts it at website/, where Uplink leaves it out of git. The
// tests in test/site hold the app and the site together, and are skipped where it is not there.
import 'dart:io';

/// Why a test that reads the website is skipped, or null where the website is there.
final String? withoutWebsite = File('website/public/index.html').existsSync() ? null : 'no website/ here: make website';
