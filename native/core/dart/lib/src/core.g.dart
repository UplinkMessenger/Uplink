// Written by `make core` from native/core. Change it there.
// ignore_for_file: type=lint
part of '../uplink_core.dart';

const _contract = 0xedb9e10e;

/// A file's checksum, or as far as it has got.
typedef Checksum = ({
  /// The SHA-256 in hex, once the file has been read to its end.
  String? sha,
  /// How many bytes have been read.
  int read,
  /// What to go on from.
  Uint8List state,
});
Checksum _readChecksum(In i) => (sha: i.maybe(() => i.text()), read: i.i64(), state: i.bytes());
void _putChecksum(Out o, Checksum v) {
  o.maybe(v.sha, (v) => o.text(v));
  o.i64(v.read);
  o.bytes(v.state);
}

typedef GainPoint = ({
  int sample,
  double gain,
});
void _putGainPoint(Out o, GainPoint v) {
  o.i64(v.sample);
  o.f64(v.gain);
}

/// The newest rows asked for of a page, oldest first, and how many there were to choose from.
typedef HistoryPage = ({
  int total,
  List<HistoryRow> rows,
});
HistoryPage _readHistoryPage(In i) => (total: i.u32(), rows: i.list(() => _readHistoryRow(i)));

/// One message, as ChatRow has it.
typedef HistoryRow = ({
  int id,
  int at,
  bool out,
  String body,
  String state,
  String? notice,
  String? mid,
  int? kept,
});
HistoryRow _readHistoryRow(In i) => (id: i.i64(), at: i.i64(), out: i.flag(), body: i.text(), state: i.text(), notice: i.maybe(() => i.text()), mid: i.maybe(() => i.text()), kept: i.maybe(() => i.i64()));

/// Which rows are found, and in what order.
enum Matching { ranked, every, phrase, words, menu, choices, exact, chats }

/// A profile picture at its three sizes, each a square JPEG. Empty where none is small enough.
typedef ProfileSizes = ({
  Uint8List sharp,
  Uint8List small,
  Uint8List full,
});
ProfileSizes _readProfileSizes(In i) => (sharp: i.bytes(), small: i.bytes(), full: i.bytes());

/// A picture as an assistant takes one.
typedef ReadyPicture = ({
  /// `image/png`, `image/jpeg`, `image/gif` or `image/webp`.
  String mime,
  Uint8List picture,
});
ReadyPicture _readReadyPicture(In i) => (mime: i.text(), picture: i.bytes());

/// A message to put in a summary's words, and how many bytes there are for it after the name it is said under.
typedef RecapLine = ({
  String text,
  int room,
});
void _putRecapLine(Out o, RecapLine v) {
  o.text(v.text);
  o.u32(v.room);
}

/// A piece of one message: as many of its letters (UTF-16's, as Dart counts them), and how they read there, with
/// one space for every gap and none at its ends.
typedef RecapPiece = ({
  int letters,
  String text,
});
RecapPiece _readRecapPiece(In i) => (letters: i.u32(), text: i.text());

/// The record with its long chats packed.
typedef Restored = ({
  /// Each page's bytes, and after them its filter of message ids where it has one, in the order of `record`.
  Uint8List pages,
  /// The record in JSON, a chat's rows being its newest and what each of its pages holds.
  String record,
  /// The length of the file it was in.
  int length,
});
Restored _readRestored(In i) => (pages: i.bytes(), record: i.text(), length: i.i64());

/// A file that is sealed, as what tells of it in the space says.
typedef SealedFile = ({
  Uint8List key,
  /// What each chunk's nonce begins with: eight bytes.
  Uint8List prefix,
  /// Its id, in hex.
  String id,
  /// How many bytes it has, unsealed.
  int size,
  /// And each chunk of it but the last.
  int chunk,
});
void _putSealedFile(Out o, SealedFile v) {
  o.bytes(v.key);
  o.bytes(v.prefix);
  o.text(v.id);
  o.i64(v.size);
  o.u32(v.chunk);
}

/// Some chunks as they are sent, and the SHA-256 of them all, in hex.
typedef SealedPiece = ({
  Uint8List bytes,
  String sha,
});
SealedPiece _readSealedPiece(In i) => (bytes: i.bytes(), sha: i.text());

typedef SearchFound = ({
  /// How many there are, with those left out.
  int total,
  /// The places of those found, among the rows asked about.
  List<int> places,
  /// Those a menu has only for what is said about them.
  List<int> about,
});
SearchFound _readSearchFound(In i) => (total: i.u32(), places: i.u32s(), about: i.u32s());

/// A message as it is searched.
typedef SearchMessage = ({
  int at,
  String title,
  /// What it is found by too: who said it, and where. None where that is what the one before it has.
  String? about,
});
void _putSearchMessage(Out o, SearchMessage v) {
  o.i64(v.at);
  o.text(v.title);
  o.maybe(v.about, (v) => o.text(v));
}

typedef SearchRow = ({
  /// Rows of a lower one come first.
  int group,
  int at,
  /// What decides between two alike.
  String title,
  String text,
  String about,
});
void _putSearchRow(Out o, SearchRow v) {
  o.i32(v.group);
  o.i64(v.at);
  o.text(v.title);
  o.text(v.text);
  o.text(v.about);
}

/// A small picture, and the size of the one it is of.
typedef SmallPicture = ({
  int width,
  int height,
  Uint8List png,
});
SmallPicture _readSmallPicture(In i) => (width: i.u32(), height: i.u32(), png: i.bytes());

/// What came of making a small picture.
typedef Thumbnail = ({
  /// Only this device's own codec may open it (HEIC, or too large to open whole).
  bool codec,
  SmallPicture? made,
});
Thumbnail _readThumbnail(In i) => (codec: i.flag(), made: i.maybe(() => _readSmallPicture(i)));

/// What the map goes by in a message.
typedef TopicMark = ({
  int at,
  /// Someone else wrote the one before.
  bool turn,
  bool mine,
  /// Ends on a question.
  bool asks,
  /// The first of its day.
  bool day,
  bool bookmark,
  /// The place after the last message of a fold that begins here; 0 where none does.
  int fold,
});
void _putTopicMark(Out o, TopicMark v) {
  o.i64(v.at);
  o.flag(v.turn);
  o.flag(v.mine);
  o.flag(v.asks);
  o.flag(v.day);
  o.flag(v.bookmark);
  o.u32(v.fold);
}

/// How a chat is cut.
typedef TopicRules = ({
  /// The fewest messages a section is ended after, but for a day, a long pause or a bookmark.
  int fewest,
  /// The most it has.
  int most,
  /// How many of the newest messages are read for what they are about.
  int reach,
  /// Only our own messages begin a section: a chat with an assistant.
  bool turns,
});
void _putTopicRules(Out o, TopicRules v) {
  o.u32(v.fewest);
  o.u32(v.most);
  o.u32(v.reach);
  o.flag(v.turns);
}

/// A section, from where the one before it ended.
typedef TopicSection = ({
  /// The place after its last message.
  int end,
  /// The same for all sections about the same thing.
  int group,
});
TopicSection _readTopicSection(In i) => (end: i.u32(), group: i.u32());

/// A voice for the mix.
typedef VoiceTrack = ({
  String path,
  /// How loud it is to be, from each of these samples on. As it was recorded until the first.
  List<GainPoint> gains,
  /// Where its samples are to go too, as they are.
  String? alone,
});
void _putVoiceTrack(Out o, VoiceTrack v) {
  o.text(v.path);
  o.list(v.gains, (v) => _putGainPoint(o, v));
  o.maybe(v.alone, (v) => o.text(v));
}

/// What a waveform is drawn from.
typedef Waveform = ({
  /// How loud it gets in each stretch of it, 0 to 1.
  List<double> peaks,
  /// How many samples it has.
  int samples,
});
Waveform _readWaveform(In i) => (peaks: i.f64s(), samples: i.i64());

/// Finds `query` in rows whose texts are folded as it is, `words` being its words. No more than `limit`; 0 for
/// all.
SearchFound searchRows({required List<SearchRow> rows, required Matching matching, required String query, required List<String> words, required int limit}) => _door.call(0, (o) {
      o.list(rows, (v) => _putSearchRow(o, v));
      o.u8(matching.index);
      o.text(query);
      o.list(words, (v) => o.text(v));
      o.u32(limit);
    }, (i) => _readSearchFound(i));

/// Begins to keep messages, and gives the number they are asked for by.
Future<int> searchOpen() => _door.ask(1, (o) {}, (i) => i.u32());

/// Keeps more, after those already there. Their places are counted from the first.
Future<void> searchAdd(int search, List<SearchMessage> messages) => _door.ask(2, (o) {
      o.u32(search);
      o.list(messages, (v) => _putSearchMessage(o, v));
    }, (i) {});

/// The sixty messages that best answer what was typed, as `Ranked` has them. `ask` is higher each time: once a
/// later one has come this one is given up, and there is none.
Future<SearchFound?> searchFind({required int search, required String typed, required int ask}) => _door.ask(3, (o) {
      o.u32(search);
      o.text(typed);
      o.i64(ask);
    }, (i) => i.maybe(() => _readSearchFound(i)));

/// Lets them go. One being searched is given up.
Future<void> searchClose(int search) => _door.ask(4, (o) => o.u32(search), (i) {});

/// The order that puts `times` oldest first, those of one moment staying as they were.
List<int> oldestFirst(List<int> times) => _door.call(5, (o) => o.i64s(times), (i) => i.u32s());

/// Reads a page of messages (JSON, deflated from `inflated` bytes, or plain where that is 0) and gives the
/// newest `take`. After `read`, only what others have said since then is counted and given.
HistoryPage historyPage({required Uint8List page, required int inflated, required int take, int? read}) => _door.call(6, (o) {
      o.bytes(page);
      o.u32(inflated);
      o.u32(take);
      o.maybe(read, (v) => o.i64(v));
    }, (i) => _readHistoryPage(i));

/// Opens the record at `path`. None where it is not just as the app writes it, has too little in long chats to
/// be worth it, or can't be read: the loader it is left to says why.
Future<Restored?> restoreHistory(String path) => _door.ask(7, (o) => o.text(path), (i) => i.maybe(() => _readRestored(i)));

/// Cuts a chat, given oldest first, into sections. `words` are those of its newest messages, the last of them
/// the newest's: as many as `reach`, and five more to look back on.
List<TopicSection> topicSections({required TopicRules rules, required List<TopicMark> marks, required List<List<int>> words}) => _door.call(8, (o) {
      _putTopicRules(o, rules);
      o.list(marks, (v) => _putTopicMark(o, v));
      o.list(words, (v) => o.u32s(v));
    }, (i) => i.list(() => _readTopicSection(i)));

/// Cuts each message into as few pieces as fit its room. One that fits, or says nothing, is one piece.
List<List<RecapPiece>> recapPieces(List<RecapLine> lines) => _door.call(9, (o) => o.list(lines, (v) => _putRecapLine(o, v)), (i) => i.list(() => i.list(() => _readRecapPiece(i))));

/// A PNG of `picture`, no more than 160 pixels either way and `most` bytes.
Future<Thumbnail> thumbnail(Uint8List picture, int most) => _door.ask(10, (o) {
      o.bytes(picture);
      o.u32(most);
    }, (i) => _readThumbnail(i));

/// The same of the picture in the file at `path`.
Future<Thumbnail> fileThumbnail(String path, int most) => _door.ask(11, (o) {
      o.text(path);
      o.u32(most);
    }, (i) => _readThumbnail(i));

/// A profile picture of a square of pixels (RGBA), `side` each way. None where not even the sharp one fits.
Future<ProfileSizes?> profileSizes(Uint8List rgba, int side) => _door.ask(12, (o) {
      o.bytes(rgba);
      o.u32(side);
    }, (i) => i.maybe(() => _readProfileSizes(i)));

/// Pixels (RGBA) as a JPEG of the first of `qualities` that takes no more than `most` bytes. None where none
/// does.
Future<Uint8List?> jpegWithin({required Uint8List rgba, required int width, required int height, required Uint8List qualities, required int most}) => _door.ask(13, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
      o.bytes(qualities);
      o.u32(most);
    }, (i) => i.maybe(() => i.bytes()));

/// Pixels (RGBA) as a JPEG with every pixel's colour kept.
Future<Uint8List?> jpegWhole({required Uint8List rgba, required int width, required int height, required int quality}) => _door.ask(14, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
      o.u8(quality);
    }, (i) => i.maybe(() => i.bytes()));

/// Cuts a drawing (RGBA pixels) out of its plain or checkered ground and gives it a white rim, as a PNG. None
/// where it has no such ground: it can be seen through already, or its edges are part of it.
Future<Uint8List?> stickerCutout({required Uint8List rgba, required int width, required int height}) => _door.ask(15, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
    }, (i) => i.maybe(() => i.bytes()));

/// The picture at `path` as Claude takes one: as it is where that fits, else smaller, or a JPEG. None where it
/// is no picture that can be opened here.
Future<ReadyPicture?> assistantPicture(String path) => _door.ask(16, (o) => o.text(path), (i) => i.maybe(() => _readReadyPicture(i)));

/// Mixes voices into one, at `out`. Their files begin with `header` bytes that are no sound; what is written has
/// none.
Future<void> mixVoices({required List<VoiceTrack> voices, required int header, required String out}) => _door.ask(17, (o) {
      o.list(voices, (v) => _putVoiceTrack(o, v));
      o.u32(header);
      o.text(out);
    }, (i) {});

/// The waveform of the sound at `path`, past a `header` of so many bytes: the loudest of each `step` samples.
Future<Waveform> waveform({required String path, required int header, required int step}) => _door.ask(18, (o) {
      o.text(path);
      o.u32(header);
      o.u32(step);
    }, (i) => _readWaveform(i));

/// Makes a voice of the sound a device decoded to `raw` (`rate` samples a second for each of its `channels`, side
/// by side): a WAV at `wav`, for a player, there only once all of it is on the disk. Until then it is
/// `.part.wav`. Its waveform has a reading for each tenth of a second.
Future<Waveform> voiceWav({required String raw, required int rate, required int channels, required String wav}) => _door.ask(19, (o) {
      o.text(raw);
      o.u32(rate);
      o.u32(channels);
      o.text(wav);
    }, (i) => _readWaveform(i));

/// The SHA-256 of `bytes`, in hex.
String sha256(Uint8List bytes) => _door.call(20, (o) => o.bytes(bytes), (i) => i.text());

/// Goes on from `after` with `bytes`, of a file that comes a piece at a time; its last piece ends it.
Checksum checksumOf({Checksum? after, required Uint8List bytes, required bool last}) => _door.call(21, (o) {
      o.maybe(after, (v) => _putChecksum(o, v));
      o.bytes(bytes);
      o.flag(last);
    }, (i) => _readChecksum(i));

/// Seals `count` chunks of the file at `path`, from `first` on, or as many as there are. None where it has
/// become shorter than it was said to be.
Future<SealedPiece?> sealPiece({required SealedFile file, required String path, required int first, required int count}) => _door.ask(22, (o) {
      _putSealedFile(o, file);
      o.text(path);
      o.u32(first);
      o.u32(count);
    }, (i) => i.maybe(() => _readSealedPiece(i)));

/// Opens the sealed chunks in `sealed`, which begins with the `first`. None where one was changed, moved, cut
/// short or sealed with another key.
Future<Uint8List?> openPiece({required SealedFile file, required int first, required Uint8List sealed}) => _door.ask(23, (o) {
      _putSealedFile(o, file);
      o.u32(first);
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// Reads at most `most` bytes more of the file at `path` into its checksum, from where `after` left off (none
/// at its start). A large file is asked for in parts, so that it can be told how far it is and never keeps a
/// thread from the rest for long.
Future<Checksum> checksum({required String path, Checksum? after, required int most}) => _door.ask(24, (o) {
      o.text(path);
      o.maybe(after, (v) => _putChecksum(o, v));
      o.i64(most);
    }, (i) => _readChecksum(i));

/// The key for what goes by a route between this device, whose private key is `own`, and each of `peers`, by
/// their compressed public keys. None for one that is no public key.
Future<List<Uint8List?>> routeKeys(Uint8List own, List<Uint8List> peers) => _door.ask(25, (o) {
      o.bytes(own);
      o.list(peers, (v) => o.bytes(v));
    }, (i) => i.list(() => i.maybe(() => i.bytes())));

/// Writes to a new file at `out` the pieces of `map` that are in the packages at `bases`. Says of each piece
/// whether it is there: 1, or 0.
Future<Uint8List> stageUpdate({required Uint8List map, required String out, required List<String> bases}) => _door.ask(26, (o) {
      o.bytes(map);
      o.text(out);
      o.list(bases, (v) => o.text(v));
    }, (i) => i.bytes());

/// The map of the package at `path`, as a release publishes it.
Future<Uint8List> updateMap(String path) => _door.ask(27, (o) => o.text(path), (i) => i.bytes());
