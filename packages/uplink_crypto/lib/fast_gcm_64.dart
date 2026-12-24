import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// AES-256-GCM, the same bytes as pointycastle's GCMBlockCipher, many times faster (Matt, 2026-11-18, of uploading to a
/// circle being slow). pointycastle's GHASH ran at under 2 MB/s and made every file sealed for a Files space
/// (packages/uplink_crypto/lib/file_seal.dart) go up and come down at that speed, whatever the connection. Here GHASH is the 4-bit table
/// method (Shoup's, as mbedTLS and most C libraries have it) on two 64-bit halves, and the counter mode drives an AES of
/// its own ([_Aes]).
///
/// Only what Files needs: a 96-bit nonce and a 128-bit tag, the tag after the sealed bytes. test/fast_gcm_test.dart
/// checks it byte for byte against pointycastle.
class FastGcm {
  FastGcm(List<int> key) : _aes = _Aes(key is Uint8List ? key : Uint8List.fromList(key)) {
    final h = Uint8List(16);
    _aes.encrypt(Uint8List(16), h);
    _table(_u64(h, 0), _u64(h, 8));
  }

  final _Aes _aes;

  /// How many times pointycastle's AES has been asked for something (a key's schedule, or one block of sixteen bytes),
  /// for a test that counts them.
  static int aesCalls = 0;

  /// The hash key H times each 4-bit value, as low and high 64-bit halves ([_table]).
  final _hl = Int64List(16), _hh = Int64List(16);

  /// What shifting four bits off the end folds back in, for each value of those bits (the field's reduction).
  static const _last4 = [0x0000, 0x1c20, 0x3840, 0x2460, 0x7080, 0x6ca0, 0x48c0, 0x54e0, 0xe100, 0xfd20, 0xd940, 0xc560, 0x9180, 0x8da0, 0xa9c0, 0xb5e0];

  /// The eight bytes of [b] at [at] as one number, big-endian; [_put64] writes one back.
  static int _u64(Uint8List b, int at) {
    var v = 0;
    for (var i = 0; i < 8; i++) {
      v = (v << 8) | b[at + i];
    }
    return v;
  }

  static void _put64(Uint8List b, int at, int v) {
    for (var i = 7; i >= 0; i--) {
      b[at + i] = v & 0xff;
      v >>>= 8;
    }
  }

  /// Fills the table from the hash key's two halves: the powers of two by halving in the field, the rest by xor.
  void _table(int vh, int vl) {
    _hl[8] = vl;
    _hh[8] = vh;
    for (var i = 4; i > 0; i >>= 1) {
      final t = (vl & 1) != 0 ? 0xe100000000000000 : 0;
      vl = (vh << 63) | (vl >>> 1);
      vh = (vh >>> 1) ^ t;
      _hl[i] = vl;
      _hh[i] = vh;
    }
    for (var i = 2; i <= 8; i *= 2) {
      for (var j = 1; j < i; j++) {
        _hh[i + j] = _hh[i] ^ _hh[j];
        _hl[i + j] = _hl[i] ^ _hl[j];
      }
    }
  }

  // The running hash, as two halves.
  int _zh = 0, _zl = 0;

  /// Folds the 16 bytes at [x] (zero past [n]) into the hash: Y = (Y xor X) * H.
  void _fold(Uint8List x, int at, int n) {
    var xh = 0, xl = 0;
    if (n == 16) {
      for (var i = 0; i < 8; i++) {
        xh = (xh << 8) | x[at + i];
      }
      for (var i = 8; i < 16; i++) {
        xl = (xl << 8) | x[at + i];
      }
    } else {
      for (var i = 0; i < 16; i++) {
        final v = i < n ? x[at + i] : 0;
        if (i < 8) {
          xh = (xh << 8) | v;
        } else {
          xl = (xl << 8) | v;
        }
      }
    }
    final yh = _zh ^ xh, yl = _zl ^ xl;
    final hh = _hh, hl = _hl;
    // Byte 15 is yl's lowest; byte i is (i < 8 ? yh : yl) shifted down by 8 * (7 - i % 8).
    var lo = yl & 0xf;
    var zh = hh[lo], zl = hl[lo];
    for (var i = 15; i >= 0; i--) {
      final b = ((i < 8 ? yh : yl) >>> (8 * (7 - (i & 7)))) & 0xff;
      lo = b & 0xf;
      final hi = b >> 4;
      if (i != 15) {
        final rem = zl & 0xf;
        zl = (zh << 60) | (zl >>> 4);
        zh = (zh >>> 4) ^ (_last4[rem] << 48) ^ hh[lo];
        zl ^= hl[lo];
      }
      final rem = zl & 0xf;
      zl = (zh << 60) | (zl >>> 4);
      zh = (zh >>> 4) ^ (_last4[rem] << 48) ^ hh[hi];
      zl ^= hl[hi];
    }
    _zh = zh;
    _zl = zl;
  }

  /// Folds [length] bytes of [data] from [from] into the hash, sixteen at a time, the last block padded with zeros.
  void _hash(Uint8List data, int from, int length) {
    var at = from;
    final end = from + length;
    while (at < end) {
      final n = end - at < 16 ? end - at : 16;
      _fold(data, at, n);
      at += n;
    }
  }

  /// Runs the counter from J0 + 1 over [input] into [out] (encrypting or decrypting alike).
  void _ctr(Uint8List j0, Uint8List input, int length, Uint8List out) {
    final first = ByteData.sublistView(j0), from = ByteData.sublistView(input), to = ByteData.sublistView(out);
    final n0 = first.getUint32(0, Endian.little), n1 = first.getUint32(4, Endian.little), n2 = first.getUint32(8, Endian.little);
    var c = first.getUint32(12);
    final ks = _aes.out;
    for (var at = 0; at < length; at += 16) {
      c = (c + 1) & 0xffffffff;
      // The count's four bytes are big-endian, the words little.
      _aes.words(n0, n1, n2, (c & 0xff) << 24 | (c & 0xff00) << 8 | (c >> 8 & 0xff00) | c >> 24);
      if (length - at >= 16) {
        to
          ..setUint32(at, from.getUint32(at, Endian.little) ^ ks[0], Endian.little)
          ..setUint32(at + 4, from.getUint32(at + 4, Endian.little) ^ ks[1], Endian.little)
          ..setUint32(at + 8, from.getUint32(at + 8, Endian.little) ^ ks[2], Endian.little)
          ..setUint32(at + 12, from.getUint32(at + 12, Endian.little) ^ ks[3], Endian.little);
      } else {
        for (var i = 0; at + i < length; i++) {
          out[at + i] = input[at + i] ^ (ks[i >> 2] >> 8 * (i & 3) & 0xff);
        }
      }
    }
  }

  /// The 16-byte tag: the hash of [aad], the sealed bytes and both their lengths in bits, xored with J0 encrypted.
  Uint8List _tag(Uint8List j0, Uint8List aad, Uint8List cipher, int cipherLength) {
    _zh = 0;
    _zl = 0;
    _hash(aad, 0, aad.length);
    _hash(cipher, 0, cipherLength);
    final lens = Uint8List(16);
    _put64(lens, 0, aad.length * 8);
    _put64(lens, 8, cipherLength * 8);
    _fold(lens, 0, 16);
    final s = Uint8List(16);
    _put64(s, 0, _zh);
    _put64(s, 8, _zl);
    final ek = Uint8List(16);
    _aes.encrypt(j0, ek);
    for (var i = 0; i < 16; i++) {
      s[i] ^= ek[i];
    }
    return s;
  }

  /// The first counter block for a 96-bit [nonce]: the nonce, then the number 1 in four bytes.
  static Uint8List _j0(Uint8List nonce) {
    if (nonce.length != 12) throw ArgumentError('a 96-bit nonce');
    return Uint8List(16)
      ..setRange(0, 12, nonce)
      ..[15] = 1;
  }

  /// [plain] sealed: its bytes then the 16-byte tag.
  Uint8List seal(Uint8List nonce, Uint8List aad, Uint8List plain) {
    final j0 = _j0(nonce);
    final out = Uint8List(plain.length + 16);
    _ctr(j0, plain, plain.length, out);
    out.setRange(plain.length, plain.length + 16, _tag(j0, aad, out, plain.length));
    return out;
  }

  /// [sealed] (its bytes then the tag) opened; null where the tag doesn't match.
  Uint8List? open(Uint8List nonce, Uint8List aad, Uint8List sealed) {
    if (sealed.length < 16) return null;
    final j0 = _j0(nonce);
    final n = sealed.length - 16;
    final tag = _tag(j0, aad, sealed, n);
    var diff = 0;
    for (var i = 0; i < 16; i++) {
      diff |= tag[i] ^ sealed[n + i];
    }
    if (diff != 0) return null;
    final out = Uint8List(n);
    _ctr(j0, sealed, n, out);
    return out;
  }
}

/// AES (FIPS 197) one way, which is all a counter mode asks of it: the four-table method pointycastle has too, but on
/// typed lists and with a block's four words as four numbers. pointycastle's makes a view and boxes for every block, and was
/// three quarters of what sealing cost (2026-12-21). Like its tables, these are looked up by what is encrypted: neither
/// takes the same time whatever that is.
class _Aes {
  _Aes(Uint8List key) : _round = _schedule(key);

  /// The round keys, four little-endian words each, one after another.
  final Uint32List _round;

  /// What [words] made of its block.
  final out = Uint32List(4);

  /// [key]'s round keys as pointycastle works them out, for one of 128, 192 or 256 bits; it refuses any other.
  static Uint32List _schedule(Uint8List key) {
    assert(++FastGcm.aesCalls > 0);
    final rounds = AESEngine().generateWorkingKey(true, KeyParameter(key)), all = Uint32List(4 * rounds.length);
    for (var i = 0; i < all.length; i++) {
      all[i] = rounds[i >> 2][i & 3];
    }
    return all;
  }

  /// The S-box: each byte's inverse in AES's field, its bits then mixed. [p] walks every byte but nothing, times three each
  /// step, and [q], divided by three each step, is always its inverse.
  static final Uint8List _s = () {
    final s = Uint8List(256);
    var p = 1, q = 1;
    do {
      p ^= _twice(p);
      q ^= q << 1;
      q ^= q << 2;
      q = (q ^ q << 4) & 0xff;
      if (q > 0x7f) q ^= 0x09;
      final round = q | q << 8;
      s[p] = (q ^ round >> 4 ^ round >> 5 ^ round >> 6 ^ round >> 7 ^ 0x63) & 0xff;
    } while (p != 1);
    return s..[0] = 0x63;
  }();

  static int _twice(int b) => b > 0x7f ? b << 1 ^ 0x11b : b << 1;

  /// What the S-box and the mixing of a column make of a byte in the column's first, second, third and fourth place.
  static final Uint32List _t0 = _mixed(0), _t1 = _mixed(8), _t2 = _mixed(16), _t3 = _mixed(24);
  static Uint32List _mixed(int by) {
    final t = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      final s = _s[i], two = _twice(s);
      final word = two | s << 8 | s << 16 | (two ^ s) << 24;
      t[i] = word << by | word >> (32 - by);
    }
    return t;
  }

  /// The block of four little-endian words, encrypted into [out].
  void words(int a, int b, int c, int d) {
    final k = _round, t0 = _t0, t1 = _t1, t2 = _t2, t3 = _t3, s = _s;
    a ^= k[0];
    b ^= k[1];
    c ^= k[2];
    d ^= k[3];
    final last = k.length - 4;
    for (var i = 4; i < last; i += 4) {
      final e = t0[a & 0xff] ^ t1[b >> 8 & 0xff] ^ t2[c >> 16 & 0xff] ^ t3[d >> 24] ^ k[i];
      final f = t0[b & 0xff] ^ t1[c >> 8 & 0xff] ^ t2[d >> 16 & 0xff] ^ t3[a >> 24] ^ k[i + 1];
      final g = t0[c & 0xff] ^ t1[d >> 8 & 0xff] ^ t2[a >> 16 & 0xff] ^ t3[b >> 24] ^ k[i + 2];
      d = t0[d & 0xff] ^ t1[a >> 8 & 0xff] ^ t2[b >> 16 & 0xff] ^ t3[c >> 24] ^ k[i + 3];
      a = e;
      b = f;
      c = g;
    }
    // The last round mixes no columns.
    out[0] = (s[a & 0xff] | s[b >> 8 & 0xff] << 8 | s[c >> 16 & 0xff] << 16 | s[d >> 24] << 24) ^ k[last];
    out[1] = (s[b & 0xff] | s[c >> 8 & 0xff] << 8 | s[d >> 16 & 0xff] << 16 | s[a >> 24] << 24) ^ k[last + 1];
    out[2] = (s[c & 0xff] | s[d >> 8 & 0xff] << 8 | s[a >> 16 & 0xff] << 16 | s[b >> 24] << 24) ^ k[last + 2];
    out[3] = (s[d & 0xff] | s[a >> 8 & 0xff] << 8 | s[b >> 16 & 0xff] << 16 | s[c >> 24] << 24) ^ k[last + 3];
  }

  /// The sixteen bytes of [from] encrypted into [to].
  void encrypt(Uint8List from, Uint8List to) {
    final a = ByteData.sublistView(from), b = ByteData.sublistView(to);
    words(a.getUint32(0, Endian.little), a.getUint32(4, Endian.little), a.getUint32(8, Endian.little), a.getUint32(12, Endian.little));
    for (var i = 0; i < 4; i++) {
      b.setUint32(4 * i, out[i], Endian.little);
    }
  }
}
