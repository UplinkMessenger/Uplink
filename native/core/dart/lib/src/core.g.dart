// Written by `make core` from native/core. Change it there.
// ignore_for_file: type=lint
part of '../uplink_core.dart';

const _contract = 0x560933da;

/// What goes to an inbox.
typedef Boxed = ({
  /// The key made for this box.
  Uint8List once,
  /// What tells the holder of the ML-KEM key of the second secret.
  Uint8List? sent,
  Uint8List sealed,
});
Boxed _readBoxed(In i) => (once: i.bytes(), sent: i.maybe(() => i.bytes()), sealed: i.bytes());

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

/// One of the devices a packet is for, and which of its keys opens it.
typedef Entry = ({
  Uint8List device,
  Uint8List prekey,
});
Entry _readEntry(In i) => (device: i.bytes(), prekey: i.bytes());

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

/// Where a device takes boxes.
typedef Inbox = ({
  Uint8List key,
  /// Its ML-KEM key, for a post-quantum box.
  Uint8List? kem,
  /// What is in the box and who it is for, in words both ends have.
  String about,
});
void _putInbox(Out o, Inbox v) {
  o.bytes(v.key);
  o.maybe(v.kem, (v) => o.bytes(v));
  o.text(v.about);
}

/// A kind that is on.
typedef KindChoice = ({
  TextKind kind,
  /// The person's own words for it, each as good as a sure sign.
  List<String> words,
});
void _putKindChoice(Out o, KindChoice v) {
  o.u8(v.kind.index);
  o.list(v.words, (v) => o.text(v));
}

/// Which kinds texts are sorted into, and how readily.
typedef KindChoices = ({
  /// The kinds that are on.
  List<KindChoice> on,
  /// How many lesser signs do for a sure one; 0 where none do.
  int lesser,
  /// A text that looks like spam isn't a delivery, a bill or the like, so that "your parcel is held, pay the fee"
  /// doesn't pass for one.
  bool spamFirst,
});
void _putKindChoices(Out o, KindChoices v) {
  o.list(v.on, (v) => _putKindChoice(o, v));
  o.u32(v.lesser);
  o.flag(v.spamFirst);
}

/// Which rows are found, and in what order.
enum Matching { ranked, every, phrase, words, menu, choices, exact, chats }

/// What can be seen of a packet without opening it.
typedef Outside = ({
  /// The key made for it, which no other packet has.
  Uint8List once,
  bool postQuantum,
  List<Entry> entries,
});
Outside _readOutside(In i) => (once: i.bytes(), postQuantum: i.flag(), entries: i.list(() => _readEntry(i)));

/// A profile picture at its three sizes, each a square JPEG. Empty where none is small enough.
typedef ProfileSizes = ({
  Uint8List sharp,
  Uint8List small,
  Uint8List full,
});
ProfileSizes _readProfileSizes(In i) => (sharp: i.bytes(), small: i.bytes(), full: i.bytes());

/// A device a packet is for, and the short-lived keys it offered.
typedef Reader = ({
  /// Its name, 16 bytes.
  Uint8List device,
  /// The name of its keys, 4 bytes.
  Uint8List prekey,
  Uint8List key,
  /// Its ML-KEM key, for a post-quantum packet.
  Uint8List? kem,
});
void _putReader(Out o, Reader v) {
  o.bytes(v.device);
  o.bytes(v.prekey);
  o.bytes(v.key);
  o.maybe(v.kem, (v) => o.bytes(v));
}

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

/// A sign that a chat with a stranger is a scam, those of the name first. What each is in words is the screens' to
/// say (lib/inbox/scams.dart).
enum ScamSign { telegram, hearts, dressed, romance, flirt, emoji, invest, support, money, job }

/// Something `seal` sealed, with what opens it.
typedef Sealed = ({
  Uint8List key,
  Uint8List bound,
  Uint8List sealed,
});
void _putSealed(Out o, Sealed v) {
  o.bytes(v.key);
  o.bytes(v.bound);
  o.bytes(v.sealed);
}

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

/// A signature to check: whose it says it is, and over what.
typedef Signed = ({
  /// The public key.
  Uint8List by,
  Uint8List message,
  Uint8List signature,
});
void _putSigned(Out o, Signed v) {
  o.bytes(v.by);
  o.bytes(v.message);
  o.bytes(v.signature);
}

/// A small picture, and the size of the one it is of.
typedef SmallPicture = ({
  int width,
  int height,
  Uint8List png,
});
SmallPicture _readSmallPicture(In i) => (width: i.u32(), height: i.u32(), png: i.bytes());

/// How strict the Spam filter is, and the person's own lists, which come before any sign.
typedef SpamChoices = ({
  /// The signs that aren't looked for.
  List<SpamSign> off,
  /// How many of the rest make a text spam.
  int signs,
  /// It takes one more where the text has a sign-in code: that often comes with a link and "act immediately".
  bool spareCodes,
  /// And one more from a short code: a company's, whose bills speak of paying and of links.
  bool spareShortCodes,
  /// A strong sign counts as two.
  bool strongDouble,
  List<String> alwaysWords,
  List<String> neverWords,
  /// Numbers, addresses or parts of names.
  List<String> alwaysSenders,
  List<String> neverSenders,
});
void _putSpamChoices(Out o, SpamChoices v) {
  o.list(v.off, (v) => o.u8(v.index));
  o.u32(v.signs);
  o.flag(v.spareCodes);
  o.flag(v.spareShortCodes);
  o.flag(v.strongDouble);
  o.list(v.alwaysWords, (v) => o.text(v));
  o.list(v.neverWords, (v) => o.text(v));
  o.list(v.alwaysSenders, (v) => o.text(v));
  o.list(v.neverSenders, (v) => o.text(v));
}

/// A sign that a text is spam. What each is in words is the screens' to say (lib/plugins/spam.dart).
enum SpamSign { link, email, prize, pressure, money, delivery, job, abroad, hidden, lonely, toll, replyy, shortlink, opener, brand }

/// Whether a text is spam, and why.
typedef SpamVerdict = ({
  bool spam,
  /// Those it shows. None were looked for where one of the person's lists decided.
  List<SpamSign> signs,
  /// How many it would take.
  int needed,
  /// The word on the person's list that made it spam.
  String? word,
  /// Its sender is on the person's list of spam.
  bool sender,
});
SpamVerdict _readSpamVerdict(In i) => (spam: i.flag(), signs: i.list(() => SpamSign.values[i.u8()]), needed: i.u32(), word: i.maybe(() => i.text()), sender: i.flag());

/// What a stranger likely is.
enum StrangerGuess { spam, business, person }

/// What a text from a stranger is about, in the order they are asked.
enum TextKind { debt, political, sales, scams, reminders, food, deliveries, appointments, notices }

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

/// A secret for the holder of a key, and what tells them of it.
typedef Wrapped = ({
  /// What goes to them: 1,088 bytes.
  Uint8List sent,
  /// The secret, 32 bytes, which both have then.
  Uint8List secret,
});
Wrapped _readWrapped(In i) => (sent: i.bytes(), secret: i.bytes());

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

/// The sign-in code in a text, its digits alone: 4 to 8 of them, or 123-456, in 400 letters at most that speak of
/// a code. What the Codes section, Android's "Copy 482913" and Ghost Keyboard all go by.
String? signInCode(String text) => _door.call(10, (o) => o.text(text), (i) => i.maybe(() => i.text()));

/// What a text from a stranger is about: the first of the kinds that are on to find itself in it.
TextKind? textKind({required String text, required List<String> senders, required KindChoices choices}) => _door.call(11, (o) {
      o.text(text);
      o.list(senders, (v) => o.text(v));
      _putKindChoices(o, choices);
    }, (i) => i.maybe(() => TextKind.values[i.u8()]));

/// Whether a text from a stranger is spam, and why.
SpamVerdict judgeSpam({required String text, required List<String> senders, required SpamChoices choices}) => _door.call(12, (o) {
      o.text(text);
      o.list(senders, (v) => o.text(v));
      _putSpamChoices(o, choices);
    }, (i) => _readSpamVerdict(i));

/// What a stranger likely is, by their number and their last words.
StrangerGuess strangerGuess(String sender, String text) => _door.call(13, (o) {
      o.text(sender);
      o.text(text);
    }, (i) => StrangerGuess.values[i.u8()]);

/// The signs of a scam in a chat's name and what a stranger last wrote in it.
List<ScamSign> scamSigns(String name, String text) => _door.call(14, (o) {
      o.text(name);
      o.text(text);
    }, (i) => i.list(() => ScamSign.values[i.u8()]));

/// Whether Android makes no notification for a text, because the list hides it. `choices` is what
/// lib/plugins/notify_hush.dart wrote; with none written, or none that can be read, every text is told of.
bool hushesText({required String choices, required int thread, required List<String> senders, required bool group, required bool stranger, required String text}) => _door.call(15, (o) {
      o.text(choices);
      o.i64(thread);
      o.list(senders, (v) => o.text(v));
      o.flag(group);
      o.flag(stranger);
      o.text(text);
    }, (i) => i.flag());

/// Gets the rules ready before the first text is asked about, so that a list about to be drawn doesn't wait.
Future<void> readyTextRules() => _door.ask(16, (o) {}, (i) {});

/// A PNG of `picture`, no more than 160 pixels either way and `most` bytes.
Future<Thumbnail> thumbnail(Uint8List picture, int most) => _door.ask(17, (o) {
      o.bytes(picture);
      o.u32(most);
    }, (i) => _readThumbnail(i));

/// The same of the picture in the file at `path`.
Future<Thumbnail> fileThumbnail(String path, int most) => _door.ask(18, (o) {
      o.text(path);
      o.u32(most);
    }, (i) => _readThumbnail(i));

/// A profile picture of a square of pixels (RGBA), `side` each way. None where not even the sharp one fits.
Future<ProfileSizes?> profileSizes(Uint8List rgba, int side) => _door.ask(19, (o) {
      o.bytes(rgba);
      o.u32(side);
    }, (i) => i.maybe(() => _readProfileSizes(i)));

/// Pixels (RGBA) as a JPEG of the first of `qualities` that takes no more than `most` bytes. None where none
/// does.
Future<Uint8List?> jpegWithin({required Uint8List rgba, required int width, required int height, required Uint8List qualities, required int most}) => _door.ask(20, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
      o.bytes(qualities);
      o.u32(most);
    }, (i) => i.maybe(() => i.bytes()));

/// Pixels (RGBA) as a JPEG with every pixel's colour kept.
Future<Uint8List?> jpegWhole({required Uint8List rgba, required int width, required int height, required int quality}) => _door.ask(21, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
      o.u8(quality);
    }, (i) => i.maybe(() => i.bytes()));

/// Cuts a drawing (RGBA pixels) out of its plain or checkered ground and gives it a white rim, as a PNG. None
/// where it has no such ground: it can be seen through already, or its edges are part of it.
Future<Uint8List?> stickerCutout({required Uint8List rgba, required int width, required int height}) => _door.ask(22, (o) {
      o.bytes(rgba);
      o.u32(width);
      o.u32(height);
    }, (i) => i.maybe(() => i.bytes()));

/// The picture at `path` as Claude takes one: as it is where that fits, else smaller, or a JPEG. None where it
/// is no picture that can be opened here.
Future<ReadyPicture?> assistantPicture(String path) => _door.ask(23, (o) => o.text(path), (i) => i.maybe(() => _readReadyPicture(i)));

/// Mixes voices into one, at `out`. Their files begin with `header` bytes that are no sound; what is written has
/// none.
Future<void> mixVoices({required List<VoiceTrack> voices, required int header, required String out}) => _door.ask(24, (o) {
      o.list(voices, (v) => _putVoiceTrack(o, v));
      o.u32(header);
      o.text(out);
    }, (i) {});

/// The waveform of the sound at `path`, past a `header` of so many bytes: the loudest of each `step` samples.
Future<Waveform> waveform({required String path, required int header, required int step}) => _door.ask(25, (o) {
      o.text(path);
      o.u32(header);
      o.u32(step);
    }, (i) => _readWaveform(i));

/// Makes a voice of the sound a device decoded to `raw` (`rate` samples a second for each of its `channels`, side
/// by side): a WAV at `wav`, for a player, there only once all of it is on the disk. Until then it is
/// `.part.wav`. Its waveform has a reading for each tenth of a second.
Future<Waveform> voiceWav({required String raw, required int rate, required int channels, required String wav}) => _door.ask(26, (o) {
      o.text(raw);
      o.u32(rate);
      o.u32(channels);
      o.text(wav);
    }, (i) => _readWaveform(i));

/// Goes on from `after` with `bytes`, of a file that comes a piece at a time; its last piece ends it.
Checksum checksumOf({Checksum? after, required Uint8List bytes, required bool last}) => _door.call(27, (o) {
      o.maybe(after, (v) => _putChecksum(o, v));
      o.bytes(bytes);
      o.flag(last);
    }, (i) => _readChecksum(i));

/// Bytes made smaller, as gzip has them.
Uint8List gzip(Uint8List bytes) => _door.call(28, (o) => o.bytes(bytes), (i) => i.bytes());

/// What `gzip` packed; none for what is not that, whole.
Uint8List? gunzip(Uint8List packed) => _door.call(29, (o) => o.bytes(packed), (i) => i.maybe(() => i.bytes()));

/// Seals `count` chunks of the file at `path`, from `first` on, or as many as there are. None where it has
/// become shorter than it was said to be.
Future<SealedPiece?> sealPiece({required SealedFile file, required String path, required int first, required int count}) => _door.ask(30, (o) {
      _putSealedFile(o, file);
      o.text(path);
      o.u32(first);
      o.u32(count);
    }, (i) => i.maybe(() => _readSealedPiece(i)));

/// Seals the chunks in `plain`, which begins with the `first` and ends where one does.
Future<Uint8List> sealChunks({required SealedFile file, required int first, required Uint8List plain}) => _door.ask(31, (o) {
      _putSealedFile(o, file);
      o.u32(first);
      o.bytes(plain);
    }, (i) => i.bytes());

/// Opens the sealed chunks in `sealed`, which begins with the `first`. None where one was changed, moved, cut
/// short or sealed with another key.
Future<Uint8List?> openChunks({required SealedFile file, required int first, required Uint8List sealed}) => _door.ask(32, (o) {
      _putSealedFile(o, file);
      o.u32(first);
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// Reads at most `most` bytes more of the file at `path` into its checksum, from where `after` left off (none
/// at its start). A large file is asked for in parts, so that it can be told how far it is and never keeps a
/// thread from the rest for long.
Future<Checksum> checksum({required String path, Checksum? after, required int most}) => _door.ask(33, (o) {
      o.text(path);
      o.maybe(after, (v) => _putChecksum(o, v));
      o.i64(most);
    }, (i) => _readChecksum(i));

/// A new private key.
Uint8List newKey() => _door.call(34, (o) {}, (i) => i.bytes());

/// Whether 32 bytes are a private key, as all but one in 2^32 are.
bool keyFits(Uint8List own) => _door.call(35, (o) => o.bytes(own), (i) => i.flag());

/// The public key of a private one; none for 32 bytes that are no private key, as one in 2^32 is.
Uint8List? publicKey(Uint8List own) => _door.call(36, (o) => o.bytes(own), (i) => i.maybe(() => i.bytes()));

/// The whole point a public key stands for: 4, then x and y, 65 bytes. None for one that is no public key.
Uint8List? publicPoint(Uint8List key) => _door.call(37, (o) => o.bytes(key), (i) => i.maybe(() => i.bytes()));

/// What the holders of two keys both arrive at: the x of one's private times the other's public. Never a key
/// by itself, always through `hkdf` first. None for a peer that is no public key.
Uint8List? agree(Uint8List own, Uint8List peer) => _door.call(38, (o) {
      o.bytes(own);
      o.bytes(peer);
    }, (i) => i.maybe(() => i.bytes()));

/// The key two people share for their conversation, by the private key of one and the public key of the other.
/// None for a peer that is no public key.
Uint8List? conversationKey(Uint8List own, Uint8List peer) => _door.call(39, (o) {
      o.bytes(own);
      o.bytes(peer);
    }, (i) => i.maybe(() => i.bytes()));

/// A signature over `message`, the same each time.
Uint8List? sign(Uint8List own, Uint8List message) => _door.call(40, (o) {
      o.bytes(own);
      o.bytes(message);
    }, (i) => i.maybe(() => i.bytes()));

/// Whether `signature` is over `message` by the holder of `by`: a public key, or the whole point of one.
bool verify({required Uint8List by, required Uint8List message, required Uint8List signature}) => _door.call(41, (o) {
      o.bytes(by);
      o.bytes(message);
      o.bytes(signature);
    }, (i) => i.flag());

/// `verify`, for many.
Future<List<bool>> verifyAll(List<Signed> signed) => _door.ask(42, (o) => o.list(signed, (v) => _putSigned(o, v)), (i) => i.list(() => i.flag()));

/// The key for what goes by a route between this device, whose private key is `own`, and each of `peers`, by
/// their public keys. None for one that is no public key.
Future<List<Uint8List?>> routeKeys(Uint8List own, List<Uint8List> peers) => _door.ask(43, (o) {
      o.bytes(own);
      o.list(peers, (v) => o.bytes(v));
    }, (i) => i.list(() => i.maybe(() => i.bytes())));

/// `clear` from one name to another (16 bytes each), who share the key `pair`, for each of `readers`. It is
/// post-quantum where all of them have an ML-KEM key here, `bound` in the way older builds can't read. None
/// where a key is none.
Uint8List? packetSeal({required Uint8List from, required Uint8List to, required Uint8List pair, required Uint8List clear, required List<Reader> readers, required bool bound}) => _door.call(44, (o) {
      o.bytes(from);
      o.bytes(to);
      o.bytes(pair);
      o.bytes(clear);
      o.list(readers, (v) => _putReader(o, v));
      o.flag(bound);
    }, (i) => i.maybe(() => i.bytes()));

/// What was said in a packet, to the holder of the private key `own` and the seed of an ML-KEM key, which are
/// those its entry for `device` names. None where anything does not fit.
Uint8List? packetOpen({required Uint8List from, required Uint8List to, required Uint8List pair, required Uint8List packet, required Uint8List device, required Uint8List own, Uint8List? seed}) => _door.call(45, (o) {
      o.bytes(from);
      o.bytes(to);
      o.bytes(pair);
      o.bytes(packet);
      o.bytes(device);
      o.bytes(own);
      o.maybe(seed, (v) => o.bytes(v));
    }, (i) => i.maybe(() => i.bytes()));

/// A packet's outside; none for what is no packet, or of a scheme from after this build.
Outside? packetOutside(Uint8List packet) => _door.call(46, (o) => o.bytes(packet), (i) => i.maybe(() => _readOutside(i)));

/// SHA-256: 32 bytes.
Uint8List sha256(Uint8List bytes) => _door.call(47, (o) => o.bytes(bytes), (i) => i.bytes());

/// Keccak-256, as Ethereum has it: not the SHA-3 it became.
Uint8List keccak256(Uint8List bytes) => _door.call(48, (o) => o.bytes(bytes), (i) => i.bytes());

/// HMAC-SHA256: 32 bytes.
Uint8List hmac(Uint8List key, Uint8List bytes) => _door.call(49, (o) {
      o.bytes(key);
      o.bytes(bytes);
    }, (i) => i.bytes());

/// HKDF-SHA256 (RFC 5869): `length` bytes for one purpose, `info`, out of a secret that is no key yet.
Uint8List hkdf({required Uint8List secret, required Uint8List salt, required Uint8List info, required int length}) => _door.call(50, (o) {
      o.bytes(secret);
      o.bytes(salt);
      o.bytes(info);
      o.u32(length);
    }, (i) => i.bytes());

/// Random bytes for a key, a name or a salt.
Uint8List randomBytes(int count) => _door.call(51, (o) => o.u32(count), (i) => i.bytes());

/// `clear` sealed with AES-256-GCM and bound to some words, which have to be said again to open it: a nonce of
/// 12 random bytes, what was sealed, and a tag of 16.
Uint8List seal({required Uint8List key, required Uint8List bound, required Uint8List clear}) => _door.call(52, (o) {
      o.bytes(key);
      o.bytes(bound);
      o.bytes(clear);
    }, (i) => i.bytes());

/// What `seal` sealed; none where any of it is not what it was sealed with.
Uint8List? unseal({required Uint8List key, required Uint8List bound, required Uint8List sealed}) => _door.call(53, (o) {
      o.bytes(key);
      o.bytes(bound);
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// `seal` for the two ends that count a nonce of their own and so need not send it. It must never be the same
/// twice for one key.
Uint8List sealAt({required Uint8List key, required Uint8List nonce, required Uint8List bound, required Uint8List clear}) => _door.call(54, (o) {
      o.bytes(key);
      o.bytes(nonce);
      o.bytes(bound);
      o.bytes(clear);
    }, (i) => i.bytes());

Uint8List? unsealAt({required Uint8List key, required Uint8List nonce, required Uint8List bound, required Uint8List sealed}) => _door.call(55, (o) {
      o.bytes(key);
      o.bytes(nonce);
      o.bytes(bound);
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// `seal_at`, with ChaCha20-Poly1305 (RFC 8439).
Uint8List chachaSeal({required Uint8List key, required Uint8List nonce, required Uint8List bound, required Uint8List clear}) => _door.call(56, (o) {
      o.bytes(key);
      o.bytes(nonce);
      o.bytes(bound);
      o.bytes(clear);
    }, (i) => i.bytes());

Uint8List? chachaUnseal({required Uint8List key, required Uint8List nonce, required Uint8List bound, required Uint8List sealed}) => _door.call(57, (o) {
      o.bytes(key);
      o.bytes(nonce);
      o.bytes(bound);
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// `sha256`, for what is large.
Future<Uint8List> sha256Large(Uint8List bytes) => _door.ask(58, (o) => o.bytes(bytes), (i) => i.bytes());

/// `unseal`, for many; none for one there is none of, too.
Future<List<Uint8List?>> unsealAll(List<Sealed?> all) => _door.ask(59, (o) => o.list(all, (v) => o.maybe(v, (v) => _putSealed(o, v))), (i) => i.list(() => i.maybe(() => i.bytes())));

/// The seed of an account's recovery words, written with one space between them (BIP-39): 64 bytes.
Uint8List wordsSeed(String words, String passphrase) => _door.call(60, (o) {
      o.text(words);
      o.text(passphrase);
    }, (i) => i.bytes());

/// PBKDF2 with HMAC-SHA256: a key of 32 bytes.
Future<Uint8List> pbkdf2({required Uint8List words, required Uint8List salt, required int rounds}) => _door.ask(61, (o) {
      o.bytes(words);
      o.bytes(salt);
      o.u32(rounds);
    }, (i) => i.bytes());

/// Argon2id (RFC 9106): a key of 32 bytes, in `memory` KiB gone over `passes` times.
Future<Uint8List> argon2id({required Uint8List password, required Uint8List salt, required int memory, required int passes, required int lanes}) => _door.ask(62, (o) {
      o.bytes(password);
      o.bytes(salt);
      o.u32(memory);
      o.u32(passes);
      o.u32(lanes);
    }, (i) => i.bytes());

/// scrypt (RFC 7914) in blocks of 8: a key of 32 bytes, at a cost of 2 to the `cost`.
Future<Uint8List> scrypt({required Uint8List password, required Uint8List salt, required int cost}) => _door.ask(63, (o) {
      o.bytes(password);
      o.bytes(salt);
      o.u8(cost);
    }, (i) => i.bytes());

/// The private key at the end of `path` from a seed (BIP-32). None where a step comes to no key, as one in
/// 2^127 does.
Uint8List? chainKey(Uint8List seed, List<int> path) => _door.call(64, (o) {
      o.bytes(seed);
      o.u32s(path);
    }, (i) => i.maybe(() => i.bytes()));

/// The public key of a private one.
Uint8List? chainPublic(Uint8List own) => _door.call(65, (o) => o.bytes(own), (i) => i.maybe(() => i.bytes()));

/// A signature over `hash`, the same each time, with the lower s of the two there are, as chains ask.
Uint8List? chainSign(Uint8List own, Uint8List hash) => _door.call(66, (o) {
      o.bytes(own);
      o.bytes(hash);
    }, (i) => i.maybe(() => i.bytes()));

/// Whose signature over `hash` it is: their public key. The last byte may be 0 or 1 too.
Uint8List? chainSigner(Uint8List hash, Uint8List signature) => _door.call(67, (o) {
      o.bytes(hash);
      o.bytes(signature);
    }, (i) => i.maybe(() => i.bytes()));

/// The public key of a private one, by its seed: 1,184 bytes.
Uint8List kemPublic(Uint8List seed) => _door.call(68, (o) => o.bytes(seed), (i) => i.bytes());

/// Whether it is a public key: of the right length, and each number in it below the most there is.
bool kemFits(Uint8List key) => _door.call(69, (o) => o.bytes(key), (i) => i.flag());

/// A new secret for the holder of `key`. None for what is no such key.
Wrapped? kemWrap(Uint8List key) => _door.call(70, (o) => o.bytes(key), (i) => i.maybe(() => _readWrapped(i)));

/// The secret `sent` tells of. One that was changed on the way comes to another secret, and nothing says so.
/// None for what is not as long as one.
Uint8List? kemUnwrap(Uint8List seed, Uint8List sent) => _door.call(71, (o) {
      o.bytes(seed);
      o.bytes(sent);
    }, (i) => i.maybe(() => i.bytes()));

/// `key` for one inbox, from someone who has `circle` too. None where a key of the inbox's is none.
Boxed? boxFor({required Uint8List circle, required Uint8List key, required Inbox inbox}) => _door.call(72, (o) {
      o.bytes(circle);
      o.bytes(key);
      _putInbox(o, inbox);
    }, (i) => i.maybe(() => _readBoxed(i)));

/// What is in a box, to the holder of the inbox's private key `own` and the seed of its ML-KEM key.
Uint8List? unbox({required Uint8List circle, required String about, required Uint8List own, Uint8List? seed, required Uint8List once, Uint8List? sent, required Uint8List sealed}) => _door.call(73, (o) {
      o.bytes(circle);
      o.text(about);
      o.bytes(own);
      o.maybe(seed, (v) => o.bytes(v));
      o.bytes(once);
      o.maybe(sent, (v) => o.bytes(v));
      o.bytes(sealed);
    }, (i) => i.maybe(() => i.bytes()));

/// `box_for`, for each of many.
Future<List<Boxed?>> boxAll({required Uint8List circle, required Uint8List key, required List<Inbox> inboxes}) => _door.ask(74, (o) {
      o.bytes(circle);
      o.bytes(key);
      o.list(inboxes, (v) => _putInbox(o, v));
    }, (i) => i.list(() => i.maybe(() => _readBoxed(i))));

/// Writes to a new file at `out` the pieces of `map` that are in the packages at `bases`. Says of each piece
/// whether it is there: 1, or 0.
Future<Uint8List> stageUpdate({required Uint8List map, required String out, required List<String> bases}) => _door.ask(75, (o) {
      o.bytes(map);
      o.text(out);
      o.list(bases, (v) => o.text(v));
    }, (i) => i.bytes());

/// The map of the package at `path`, as a release publishes it.
Future<Uint8List> updateMap(String path) => _door.ask(76, (o) => o.text(path), (i) => i.bytes());
