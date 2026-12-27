// The same test phone and the same delivery conditions on both versions.
part of 'friends.dart';

Future<void> _until(String what, FutureOr<bool> Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!await ready()) {
    if (elapsed.elapsed > const Duration(seconds: 80)) throw StateError('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

class _Endpoint implements HubLink {
  _Endpoint(this.link, this.phone);
  final HubLink link;
  final _Phone phone;

  // Leave all hub controls alone. Drop one delivery in ten and duplicate a
  // different one on the receiving socket, before the app handles either.
  @override
  Stream<Object> get said => link.said.expand<Object>((frame) {
    if (phone.disturb && phone.frames < 20 && frame is List<int> && frame.isNotEmpty && frame.first == 1) {
      switch (++phone.frames % 10) {
        case 0:
          phone.dropped++;
          return const [];
        case 3:
          phone.repeated++;
          return [frame, frame];
      }
    }
    return [frame];
  });

  @override
  void say(Object message) => link.say(message);
  @override
  Future<void> close() => link.close();
}

// Keep choices beside the synthetic account only. In particular no platform
// preference writes are used for the account's history and read queues.
class _Prefs extends AppState {
  _Prefs(this.values);
  final Map<String, String> values;
  @override
  String choice(String key, String fallback) => values[key] ?? fallback;
  @override
  bool flag(String key, {bool fallback = true}) => choice(key, fallback ? 'on' : 'off') == 'on';
  @override
  void keep(String key, String value) => values[key] = value;
  @override
  void set(String key, String value) {
    if (values[key] == value) return;
    keep(key, value);
    notifyListeners();
  }
}

abstract class _Phone implements PeerBook {
  _Phone(this.p, {required this.name, NetKeys? keys, String device = '', this.mine, List<String>? devices}) : devices = devices ?? [] {
    folder = Directory('${p.home.path}/friends')..createSync(recursive: true);
    final saved = _file('install.json');
    if (saved.existsSync()) {
      final map = jsonDecode(saved.readAsStringSync()) as Map;
      this.keys = keys ?? NetKeys.fromScalar((map['scalar'] as List).cast<int>());
      this.device = device.isEmpty ? map['device'] as String : device;
      choices.addAll((map['choices'] as Map).cast<String, String>());
      secrets.kept.addAll((map['testStore'] as Map).cast<String, String>());
      directory = map['directory'] as String;
      history = base64Decode(map['history'] as String);
    } else {
      this.keys = keys ?? NetKeys.generate();
      this.device = device.isEmpty ? NetCrypto.hex(NetCrypto.randomBytes(16)) : device;
    }
    previousDevice = HubCarrier.device;
    HubCarrier.device = this.device;
  }

  final harness.Peer p;
  final String name;
  final Uint8List? mine;
  List<String> devices;
  late final String device, previousDevice;
  late final NetKeys keys;
  late final Directory folder;
  late final HubCarrier hub;
  late final Switchboard board;
  late final Buddies buddies;
  late final UsernameChats chats;
  late final Friends contact;
  OwnRoom? own;
  late final prefs = _Prefs(choices);
  final choices = <String, String>{};
  final secrets = MemoryFsStore();
  String directory = '[]';
  Uint8List? history;
  bool disturb = false;
  int frames = 0, dropped = 0, repeated = 0;
  Duration offset = Duration.zero;
  DateTime clock() => DateTime.now().add(offset);
  File _file(String name) => File('${folder.path}/$name');
  String get id => keys.id;

  Future<HubLink> dial(String url) async {
    if (url != p.url) throw StateError('Only the relay for this round may be dialled');
    return _Endpoint(await dialHub(url), this);
  }

  void addContact(String username, NetKeys other) {
    final rows = jsonDecode(directory) as List;
    if (rows.any((row) => row['i'] == other.id)) return;
    rows.add(Buddy(username: username, id: other.id, key: base64Encode(other.public)).toJson());
    directory = jsonEncode(rows);
  }

  @override
  Peer? byId(String who) {
    if (who == id && mine != null) return Peer(id: id, key: mine);
    final buddy = buddies.byId(who);
    if (buddy == null || !const {'yes', 'asked', 'invited'}.contains(buddy.state)) return null;
    final pair = NetCrypto.conversationKey(keys, base64Decode(buddy.key));
    return pair == null ? null : Peer(id: who, key: NetCrypto.netKey(pair), address: '@${buddy.username}');
  }

  Future<void> connect({required bool claim}) async {
    await hub.start();
    await _until('hub sign-in', () => hub.state.value == CarrierState.up);
    if (claim) {
      final answer = hub.handles.firstWhere((m) => m['dir'] == 'claim' || m['dir'] == 'err');
      expect(hub.sayHandles({'dir': 'claim', 'name': name}), isTrue);
      final reply = await answer.timeout(const Duration(seconds: 15));
      expect(reply['ok'], isTrue, reason: 'Claim $name');
    }
    if (own != null) await _until('account room', () => own!.joined);
  }

  Future<Uint8List> exportHistory();
  Future<void> save() async {
    final bytes = await exportHistory();
    _file('install.json').writeAsStringSync(
      jsonEncode({
        'scalar': keys.scalar.toList(),
        'device': device,
        'choices': choices,
        'testStore': secrets.kept,
        'directory': directory,
        'history': base64Encode(bytes),
      }),
      flush: true,
    );
  }

  Future<void> away() async {
    await hub.stop();
    await _until('offline', () => hub.state.value != CarrierState.up);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  Future<void> back() => connect(claim: false);
}

class _Directory {
  _Directory(this.phone);
  final _Phone phone;
  Future<({String id, String key})> me() async => (id: phone.id, key: base64Encode(phone.keys.public));
  String get username => phone.name;
  String get displayName => phone.name;
  String get bio => '';
  Future<String> kept() async => phone.directory;
  Future<void> keep(String json) async => phone.directory = json;
  Future<({String id, String key})?> whois(String username) async {
    final answer = phone.hub.handles.firstWhere((m) => m['dir'] == 'whois' && m['name'] == username && !m.containsKey('at'));
    expect(phone.hub.sayHandles({'dir': 'whois', 'name': username}), isTrue);
    final row = await answer.timeout(const Duration(seconds: 15));
    return row['id'] is String ? (id: row['id'] as String, key: row['key'] as String) : null;
  }
}

class _Device {
  _Device(this.phone);
  final FriendInstall phone;
  bool get internet => phone.hub.state.value == CarrierState.up;
  late final Listenable changed = Listenable.merge([phone.buddies, phone.hub.state]);
  bool get numbers => false;
  String get relay => phone.p.url;
  ({String device, String name})? get thisDevice => phone.mine == null ? null : (device: phone.device, name: phone.device);
  Future<String?> vouch(String device, String hub) async => device == hub && phone.devices.contains(device) ? device : null;
  Future<List<String>?> listedDevices() async => phone.mine == null ? null : [...phone.devices];
  Future<bool> probe() async => internet;
  Future<void> setFriend(String address, String state) => throw UnsupportedError('Phone numbers');
  Future<void> offerKeys(String address) => throw UnsupportedError('Phone numbers');
}
