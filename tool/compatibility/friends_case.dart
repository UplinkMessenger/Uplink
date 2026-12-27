// Real Friends installs at both ends. Rendezvous files carry phase names only.
part of 'friends.dart';

typedef _Message = Map<String, Object?>;

class _Conversation {
  _Conversation(this.p, this.phone, this.address);
  final harness.Peer p;
  final FriendInstall phone;
  final String address;
  bool get begins => p.role == 'a';
  int count = 0;
  Future<List<_Message>> rows() => phone.rows(address);

  Future<void> send(String words) async {
    expect(await phone.contact.sendText(address, words), isTrue, reason: 'Friends sent row ${count + 1}');
  }

  // Observe the actual rows, including their order, after the last receipt.
  // File cards carry a random channel and file keys. Compare the visible label
  // here and the fetched contents separately; never export the card.
  List<Object?> view(List<_Message> messages) => [
    for (final row in messages) [_visible(row['body'] as String), row['outgoing'], row['state']],
  ];

  String _visible(String text) => FileCard.of(text) == null ? text : text.split('\n').first;

  Future<List<_Message>> settled(String phase, int total) async {
    late List<_Message> all;
    await _until(phase, () async {
      all = await rows();
      return all.length >= total && all.every((r) => r['state'] == (r['outgoing'] == true ? 'delivered' : 'received'));
    });
    expect(all.length, total, reason: phase);
    return all;
  }

  Future<void> exchange(String phase, {required bool fromA, required List<String> words}) async {
    final sending = begins == fromA;
    if (sending) {
      for (final word in words) {
        await send(word);
      }
    }
    final all = await settled(phase, count + words.length);
    final changed = all.skip(count).toList();
    expect(changed.map((r) => r['body']), words, reason: phase);
    expect(changed.every((r) => r['outgoing'] == sending), isTrue, reason: phase);
    count = all.length;
    p.record(phase, view(changed));
    await p.barrier(phase);
  }

  Future<void> files() async {
    final store = FilesStore.forTest(
      base: Uri.parse(p.url).replace(scheme: 'http', path: '/files'),
      signer: KeysSigner(phone.keys),
      data: Directory('${phone.folder.path}/files'),
      name: phone.name,
    );
    await store.start();
    try {
      for (final example in [
        (
          name: 'picture.png',
          mime: 'image/png',
          bytes: base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='),
        ),
        (name: 'notes.txt', mime: 'text/plain', bytes: utf8.encode('A file for a friend.\nLine two. 🌍\n')),
      ]) {
        final name = example.name, bytes = example.bytes;
        if (begins) {
          final file = File('${phone.folder.path}/$name')..writeAsBytesSync(bytes);
          final seed = FileCard.seedOf(NetCrypto.randomBytes(32));
          final upload = await store.uploadForChat(
            FileCard.channelOf(seed),
            OutgoingFile(path: file.path, name: name, size: bytes.length, mime: example.mime),
            byName: phone.name,
            thumbMost: FileCard.thumbMost(1),
            moved: () {},
          );
          await _until('upload $name', () => store.transfers.isEmpty);
          await send(FileCard(seed: seed, files: [upload]).words);
        }
        final row = (await settled(name, ++count)).last;
        final card = FileCard.of(row['body'] as String, by: address, at: row['date'] as int)!;
        final item = card.files.single;
        expect(item.name, name);
        expect(item.size, bytes.length);
        if (!begins) {
          final file = await store.fetch(FileCard.channelOf(card.seed), item);
          expect(await File(file).readAsBytes(), bytes);
        }
        p.record(name, [
          ...view([row]),
          item.name,
          item.size,
          item.mime,
        ]);
        await p.barrier(name);
      }
    } finally {
      await store.clear();
    }
  }

  File get _before => File('${phone.folder.path}/before.json');

  Future<void> beforeRestart() async {
    await p.barrier('claimed');
    if (begins) {
      final asked = await phone.buddies.add(address.substring(1));
      p.record('asked', [asked.username, asked.state]);
      await p.put('requested');
    } else {
      await _until('friend request', () => phone.buddies.requests.isNotEmpty);
      final request = phone.buddies.requests.single;
      expect('@${request.username}', address);
      p.record('invited', [request.username, request.state]);
      await p.get('requested');
      await phone.buddies.accept(request);
    }
    await _until('friend accepted', () => phone.buddies.friends.isNotEmpty);
    final other = phone.buddies.friends.single;
    expect('@${other.username}', address);
    await phone.contact.look();
    await _until('friend in directory', () => phone.contact.isFriend(address));
    p.record('accepted', [other.username, other.state]);
    await p.barrier('friendship');

    const first = 'See you by the lake 🛶';
    await exchange('first', fromA: true, words: [first]);
    await exchange('hundred', fromA: true, words: [for (var i = 1; i <= 100; i++) 'Message $i']);
    await exchange('answer', fromA: false, words: [_answer(first, 'At seven?')]);
    // Username messages have the app's follow-up correction and local row
    // deletion. There is no remote mutation of the original message.
    await exchange('correction', fromA: false, words: [_correction('At eight?')]);
    final target = (await rows()).first;
    await exchange('reaction', fromA: false, words: [_reaction(target, false)]);
    await exchange('reaction removed', fromA: false, words: [_reaction(target, true)]);
    await exchange('remove here', fromA: true, words: ['Keep on the sender only']);
    if (!begins) {
      await phone.remove((await rows()).last['id'] as int);
      count--;
    }
    final afterDelete = await settled('deleted', count);
    p.record('deletion', [afterDelete.length, afterDelete.last['body']]);
    await p.barrier('deleted');
    await files();

    if (begins) {
      await p.get('away');
      await send('While you were away');
      final queued = (await rows()).last;
      p.record('away', [queued['body'], queued['state']]);
      await p.put('sent while away');
    } else {
      await phone.away();
      await p.put('away');
      await p.get('sent while away');
      expect((await rows()).length, count);
      await phone.back();
    }
    final all = await settled('back', ++count);
    expect(all.last['body'], 'While you were away');
    final snapshot = view(all);
    if (!begins) _before.writeAsStringSync(jsonEncode(snapshot), flush: true);
    p.record('before restart', snapshot);
    await p.barrier('saved');
  }

  Future<void> afterRestart() async {
    if (!begins) {
      await _until('friend after restart', () => phone.contact.isFriend(address));
      final restored = await rows();
      expect(restored.last['body'], 'While you were away');
      expect(restored.where((m) => m['body'] == 'Keep on the sender only'), isEmpty);
      count = restored.length;
      final now = view(restored);
      expect(now, jsonDecode(_before.readAsStringSync()));
      p.record('restored', now);
    }
    await p.barrier('reopened');
    await exchange('after restart', fromA: false, words: ['Back again']);

    // Inject on the first twenty deliveries only. Retransmissions see a
    // healthy connection and have to repair both holes without visible copies.
    if (!begins) phone.disturb = true;
    await p.barrier('loss enabled');
    await exchange('loss and repeats', fromA: true, words: [for (var i = 1; i <= 20; i++) 'Retry $i']);
    if (!begins) {
      expect(phone.dropped, 2);
      expect(phone.repeated, 2);
      p.record('injected', [phone.dropped, phone.repeated]);
    }
    final all = await settled('after retry', count);
    p.record('after retry', view(all));

    // Let the ordinary six-hour renewal run on the next exchange, without
    // replacing this device, its key store, or the connection.
    final writes = phone.secrets.writes;
    phone.offset = const Duration(hours: 7);
    await p.barrier('renewal due');
    // A typing indication from each end offers both fresh keys. In the
    // release, envelope times come from the wall clock even when the key
    // store has its own clock. Keep a single writer for the last two texts
    // so clocks seven hours apart never reorder the comparison.
    // This headless device has no app-wide presence monitor. Use its
    // switchboard directly for this quiet, acknowledged-by-nobody signal.
    final friend = phone.byId(phone.buddies.friends.single.id)!;
    final sent = await phone.board.send(friend, Envelope(kind: 'typing', body: {'on': false}, ack: false));
    expect(sent.sent, isTrue);
    await _until('renewed', () => phone.secrets.writes > writes);
    p.record('renewed', true);
    await p.barrier('fresh keys');
    await exchange('after renewal', fromA: true, words: ['Still here?', 'A second message after renewal']);
    await p.barrier('finished');
  }
}

Future<void> friends(harness.Peer p) async {
  final begins = p.role == 'a';
  final phone = FriendInstall(p, name: begins ? 'amelia' : 'brian');
  final conversation = _Conversation(p, phone, begins ? '@brian' : '@amelia');
  await phone.start(claim: !p.restarted);
  try {
    if (!p.restarted) {
      await conversation.beforeRestart();
      if (!begins) {
        await p.restart();
        return;
      }
    }
    await conversation.afterRestart();
  } finally {
    await phone.stop();
  }
}
