import 'message_search.dart';

export 'palette_web.dart';

// Browser messages use the same in-memory matcher as the other web rows.
WorkerFactory? get platformSearch => null;
