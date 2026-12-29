import 'dart:convert';
import 'package:ghost_messaging/plugins/live/catalog.dart';
import 'package:ghost_messaging/plugins/live/network.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/runtime.dart';
import 'package:ghost_messaging/plugins/live/space.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const destination = (circle: 'c', space: 's', label: 'Studio / Live shows');
final invite = 'https://uplinkmessenger.com/join/#${'a' * 64}.R2FtZSBuaWdodA';
const video = 'AbcD0123456';

class TestSpace implements LiveDelivery {
  final messages = <String>[];
  final todo = <Command>[];
  bool allowedNow = true;
  Future<void>? sending, granting;
  int revoked = 0;
  @override
  List<LiveDestination> get options => [destination];
  @override
  List<Participant> people(LiveDestination target) => [(id: 'mod', name: 'Sam Rivera')];
  @override
  Future<LiveGrant> grant(LiveDestination target, Set<String> moderators) async {
    if (granting case final pending?) await pending;
    return LiveGrant('agent', 'device', target.circle, target.space, {'device', ...moderators});
  }

  @override
  bool allowed(LiveGrant grant) => allowedNow;
  @override
  Future<void> revoke(LiveGrant grant) async {
    revoked++;
  }

  @override
  Future<bool> send(LiveGrant grant, String text, bool Function() active, {Command? reply}) async {
    if (sending case final pending?) await pending;
    if (!active() || !allowedNow) return false;
    messages.add(text);
    return true;
  }

  @override
  List<Command> commands(LiveGrant grant) {
    final list = todo.toList();
    todo.clear();
    return list;
  }
}

class Fixture {
  final space = TestSpace();
  String? saved;
  bool on = true;
  int calls = 0;
  late final storage = LiveStorage(() async => saved, (value) async {
    saved = value;
  });
  LiveRuntime runtime(
    LiveProvider p, {
    bool desktop = true,
    bool android = false,
    Future<bool> Function(String)? open,
    LiveOAuth? oauth,
    MockClient? client,
    bool synchronous = false,
  }) => LiveRuntime(
    provider: p,
    auth: oauth ?? liveSignIns[p.id],
    desktop: desktop,
    android: android,
    delivery: space,
    owner: 'test',
    digest: p.programHash,
    enabled: () => on,
    storage: storage,
    alert: (_) {},
    open: open ?? (_) async => false,
    networkFactory: (hosts) => synchronous ? WidgetNetwork(this) : LiveNetwork(hosts, client: client ?? MockClient(service)),
  );
  Future<http.Response> service(http.Request req) async {
    calls++;
    final data = switch (req.url.path) {
      '/youtube/v3/videos' => {
        'items': [
          {
            'id': video,
            'status': {'privacyStatus': 'public'},
            'liveStreamingDetails': {'activeLiveChatId': 'chat'},
          },
        ],
      },
      '/youtube/v3/liveChat/messages' => {
        'nextPageToken': 'page2',
        'pollingIntervalMillis': 30000,
        'items': [
          for (final (i, q) in ['How do you choose a camera for a small studio?', 'Can we see the lighting setup?', 'When is the next live show?'].indexed)
            {
              'id': 'q$i',
              'snippet': {
                'type': 'textMessageEvent',
                'authorChannelId': 'user$i',
                'liveChatId': 'chat',
                'publishedAt': DateTime.now().toUtc().toIso8601String(),
                'textMessageDetails': {'messageText': q},
              },
            },
        ],
      },
      '/oauth2/token' => {'access_token': 'fake', 'refresh_token': 'renew', 'expires_in': 3600},
      '/oauth2/validate' => {'login': 'studio', 'user_id': '41', 'client_id': 'unit-client'},
      '/helix/users' => {
        'data': [
          {'id': '41', 'login': 'studio'},
        ],
      },
      '/helix/streams' => {
        'data': [
          {'id': 'stream', 'user_id': '41', 'user_login': 'studio', 'type': 'live'},
        ],
      },
      _ => throw StateError('Unrecognized request'),
    };
    return http.Response(jsonEncode(data), 200);
  }
}

class WidgetNetwork extends LiveNetwork {
  WidgetNetwork(this.fixture) : super({}, client: MockClient(fixture.service));
  final Fixture fixture;
  @override
  Future<LiveResponse> getJson(Uri uri, {Map<String, String> headers = const {}}) async {
    final res = await fixture.service(http.Request('GET', uri));
    return (status: res.statusCode, headers: res.headers, data: jsonDecode(res.body) as Map<String, dynamic>);
  }
}
