// Classroom message encryption, byte-for-byte the web's scheme
// (src/lib/encryption.ts) so a message written on the site reads in the
// app and the other way round:
//
//   key  = PBKDF2-HMAC-SHA256(password = classId + suffix,
//                             salt = classId, 100000 iterations, 32 bytes)
//   wire = E2EE::AES-GCM::<iv base64>::<ciphertext+tag base64>
//          (AES-256-GCM, 12-byte random IV, 16-byte tag appended —
//          exactly what WebCrypto's subtle.encrypt returns)
//
// Honest note, same as the backend map's: this is obfuscation, not
// end-to-end encryption — anyone who knows a class id and reads the web
// bundle can derive the key. The app replicates it for interop and does
// not "improve" it unilaterally; a real v2 needs both fleets to move
// together. Plaintext is never logged anywhere in this file's callers.
//
// No AES package is in the bundle and none was added for this pack, so
// AES-256 (encrypt direction only, which is all GCM needs), GHASH and
// PBKDF2 are implemented here and pinned by tests: a NIST GCM vector and
// a wire vector produced by the web algorithm itself.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The suffix the web concatenates to the class id before PBKDF2.
/// Copied from src/lib/encryption.ts; changing it on one side only would
/// make the two fleets unable to read each other.
const _keySuffix = 'default_secret_for_client_derivations';

const _iterations = 100000;
const _wirePrefix = 'E2EE::AES-GCM::';

/// Derived keys by class id. PBKDF2 at 100k iterations is deliberately
/// slow; a discussion screen decrypts a page of messages with one key.
final _keyCache = <String, Uint8List>{};

Uint8List _deriveKey(String classId) {
  final cached = _keyCache[classId];
  if (cached != null) return cached;
  final password = utf8.encode('$classId$_keySuffix');
  final salt = utf8.encode(classId);
  final hmac = Hmac(sha256, password);
  // PBKDF2 with a 32-byte output is a single block: U1..Uc XORed.
  var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final block = Uint8List.fromList(u);
  for (var i = 1; i < _iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < block.length; j++) {
      block[j] ^= u[j];
    }
  }
  if (_keyCache.length > 32) _keyCache.clear();
  _keyCache[classId] = block;
  return block;
}

/// Encrypts [plaintext] for [classId] into the web wire format.
/// [ivOverride] exists for the interop test vector only.
String encryptClassroomMessage(String plaintext, String classId,
    {Uint8List? ivOverride}) {
  final random = math.Random.secure();
  final iv = ivOverride ??
      Uint8List.fromList(List.generate(12, (_) => random.nextInt(256)));
  final sealed = aesGcmEncrypt(_deriveKey(classId), iv, utf8.encode(plaintext));
  return '$_wirePrefix${base64Encode(iv)}::${base64Encode(sealed)}';
}

/// Decrypts a wire message. A message that is not in the wire format is
/// returned as-is (the web does the same for legacy/plain rows); a wire
/// message that fails its tag reads as an Arabic placeholder, never as
/// garbage and never as an exception in the list.
String decryptClassroomMessage(String wire, String classId) {
  if (!wire.startsWith('E2EE::')) return wire;
  final parts = wire.split('::');
  if (parts.length < 4) return 'رسالة بصيغة غير معروفة';
  try {
    final iv = base64Decode(parts[2]);
    final sealed = base64Decode(parts[3]);
    final plain = aesGcmDecrypt(_deriveKey(classId), iv, sealed);
    if (plain == null) return 'تعذر فك تشفير الرسالة';
    return utf8.decode(plain);
  } catch (_) {
    return 'تعذر فك تشفير الرسالة';
  }
}

/// True when [wire] has the exact shape the server accepts for a send:
/// the prefix, a 12-byte IV and a sealed body of sane size.
bool isClassroomWireFormat(String wire) {
  if (!wire.startsWith(_wirePrefix) || wire.length > 8192) return false;
  final parts = wire.split('::');
  if (parts.length != 4) return false;
  try {
    return base64Decode(parts[2]).length == 12 &&
        base64Decode(parts[3]).length >= 17;
  } catch (_) {
    return false;
  }
}

// --- AES-256-GCM -----------------------------------------------------------

/// Seals [plaintext] under [key] (32 bytes) and [iv] (12 bytes);
/// returns ciphertext with the 16-byte GCM tag appended.
Uint8List aesGcmEncrypt(List<int> key, List<int> iv, List<int> plaintext) {
  final cipher = _Aes256(key);
  final h = cipher.encryptBlock(Uint8List(16));
  final j0 = Uint8List(16)
    ..setRange(0, 12, iv)
    ..[15] = 1;
  final ciphertext = _gcmCrypt(cipher, j0, plaintext);
  final tag = _gcmTag(cipher, h, j0, ciphertext);
  return Uint8List.fromList([...ciphertext, ...tag]);
}

/// Opens a sealed body, or null when the tag does not verify.
Uint8List? aesGcmDecrypt(List<int> key, List<int> iv, List<int> sealed) {
  if (sealed.length < 16) return null;
  final ciphertext = sealed.sublist(0, sealed.length - 16);
  final tag = sealed.sublist(sealed.length - 16);
  final cipher = _Aes256(key);
  final h = cipher.encryptBlock(Uint8List(16));
  final j0 = Uint8List(16)
    ..setRange(0, 12, iv)
    ..[15] = 1;
  final expected = _gcmTag(cipher, h, j0, ciphertext);
  var diff = 0;
  for (var i = 0; i < 16; i++) {
    diff |= expected[i] ^ tag[i];
  }
  if (diff != 0) return null;
  return _gcmCrypt(cipher, j0, ciphertext);
}

Uint8List _gcmCrypt(_Aes256 cipher, Uint8List j0, List<int> input) {
  final output = Uint8List(input.length);
  final counter = Uint8List.fromList(j0);
  for (var offset = 0; offset < input.length; offset += 16) {
    // inc32: only the last four bytes count up.
    var carry = 1;
    for (var i = 15; i >= 12 && carry != 0; i--) {
      final sum = counter[i] + carry;
      counter[i] = sum & 0xff;
      carry = sum >> 8;
    }
    final keystream = cipher.encryptBlock(counter);
    final chunk = math.min(16, input.length - offset);
    for (var i = 0; i < chunk; i++) {
      output[offset + i] = input[offset + i] ^ keystream[i];
    }
  }
  return output;
}

Uint8List _gcmTag(
    _Aes256 cipher, Uint8List h, Uint8List j0, List<int> ciphertext) {
  // GHASH over the ciphertext (no AAD in the web scheme), then the
  // length block: 0 bits of AAD, ciphertext length in bits.
  var y = Uint8List(16);
  for (var offset = 0; offset < ciphertext.length; offset += 16) {
    final chunk = math.min(16, ciphertext.length - offset);
    for (var i = 0; i < chunk; i++) {
      y[i] ^= ciphertext[offset + i];
    }
    y = _ghashMultiply(y, h);
  }
  final lengths = Uint8List(16);
  var bits = ciphertext.length * 8;
  for (var i = 15; i >= 8; i--) {
    lengths[i] = bits & 0xff;
    bits >>= 8;
  }
  for (var i = 0; i < 16; i++) {
    y[i] ^= lengths[i];
  }
  y = _ghashMultiply(y, h);
  final mask = cipher.encryptBlock(j0);
  return Uint8List.fromList(
      List.generate(16, (i) => y[i] ^ mask[i], growable: false));
}

/// Multiplication in GF(2^128) with the GCM polynomial, bit-reflected
/// the way the spec defines it.
Uint8List _ghashMultiply(Uint8List x, Uint8List h) {
  final z = Uint8List(16);
  final v = Uint8List.fromList(h);
  for (var i = 0; i < 16; i++) {
    for (var bit = 7; bit >= 0; bit--) {
      if ((x[i] >> bit) & 1 == 1) {
        for (var j = 0; j < 16; j++) {
          z[j] ^= v[j];
        }
      }
      final lsb = v[15] & 1;
      for (var j = 15; j > 0; j--) {
        v[j] = (v[j] >> 1) | ((v[j - 1] & 1) << 7);
      }
      v[0] >>= 1;
      if (lsb == 1) v[0] ^= 0xe1;
    }
  }
  return z;
}

// --- AES-256 block cipher (encrypt only) -----------------------------------

class _Aes256 {
  _Aes256(List<int> key) : _roundKeys = _expandKey(key);

  final List<Uint8List> _roundKeys;

  static final Uint8List _sBox = _buildSBox();

  /// The S-box computed from its definition (multiplicative inverse in
  /// GF(2^8), then the affine transform) instead of a 256-entry table
  /// typed by hand.
  static Uint8List _buildSBox() {
    int multiply(int a, int b) {
      var result = 0;
      var x = a;
      var y = b;
      while (y != 0) {
        if (y & 1 == 1) result ^= x;
        x = ((x << 1) ^ ((x & 0x80) != 0 ? 0x11b : 0)) & 0xff;
        y >>= 1;
      }
      return result;
    }

    final box = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      var inverse = 0;
      if (i != 0) {
        // i^254 is the inverse in GF(2^8).
        var base = i;
        var exponent = 254;
        inverse = 1;
        while (exponent != 0) {
          if (exponent & 1 == 1) inverse = multiply(inverse, base);
          base = multiply(base, base);
          exponent >>= 1;
        }
      }
      var s = inverse;
      var rotated = inverse;
      for (var r = 0; r < 4; r++) {
        rotated = ((rotated << 1) | (rotated >> 7)) & 0xff;
        s ^= rotated;
      }
      box[i] = (s ^ 0x63) & 0xff;
    }
    return box;
  }

  static List<Uint8List> _expandKey(List<int> key) {
    // Nk = 8 words, Nr = 14 rounds, 60 words of round key.
    final words =
        List<Uint8List>.generate(60, (_) => Uint8List(4), growable: false);
    for (var i = 0; i < 8; i++) {
      words[i].setRange(0, 4, key, i * 4);
    }
    const rcon = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40];
    for (var i = 8; i < 60; i++) {
      final temp = Uint8List.fromList(words[i - 1]);
      if (i % 8 == 0) {
        final first = temp[0];
        temp[0] = _sBox[temp[1]] ^ rcon[i ~/ 8 - 1];
        temp[1] = _sBox[temp[2]];
        temp[2] = _sBox[temp[3]];
        temp[3] = _sBox[first];
      } else if (i % 8 == 4) {
        for (var j = 0; j < 4; j++) {
          temp[j] = _sBox[temp[j]];
        }
      }
      for (var j = 0; j < 4; j++) {
        words[i][j] = words[i - 8][j] ^ temp[j];
      }
    }
    return List.generate(15, (round) {
      final roundKey = Uint8List(16);
      for (var w = 0; w < 4; w++) {
        roundKey.setRange(w * 4, w * 4 + 4, words[round * 4 + w]);
      }
      return roundKey;
    }, growable: false);
  }

  Uint8List encryptBlock(List<int> block) {
    final state = Uint8List.fromList(block);
    _addRoundKey(state, _roundKeys[0]);
    for (var round = 1; round < 14; round++) {
      _subBytes(state);
      _shiftRows(state);
      _mixColumns(state);
      _addRoundKey(state, _roundKeys[round]);
    }
    _subBytes(state);
    _shiftRows(state);
    _addRoundKey(state, _roundKeys[14]);
    return state;
  }

  static void _addRoundKey(Uint8List state, Uint8List roundKey) {
    for (var i = 0; i < 16; i++) {
      state[i] ^= roundKey[i];
    }
  }

  static void _subBytes(Uint8List state) {
    for (var i = 0; i < 16; i++) {
      state[i] = _sBox[state[i]];
    }
  }

  /// State is column-major: byte (row, col) lives at col * 4 + row.
  static void _shiftRows(Uint8List state) {
    final copy = Uint8List.fromList(state);
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 4; col++) {
        state[col * 4 + row] = copy[((col + row) % 4) * 4 + row];
      }
    }
  }

  static int _xtime(int value) =>
      ((value << 1) ^ ((value & 0x80) != 0 ? 0x1b : 0)) & 0xff;

  static void _mixColumns(Uint8List state) {
    for (var col = 0; col < 4; col++) {
      final i = col * 4;
      final a = state[i], b = state[i + 1], c = state[i + 2], d = state[i + 3];
      state[i] = _xtime(a) ^ (_xtime(b) ^ b) ^ c ^ d;
      state[i + 1] = a ^ _xtime(b) ^ (_xtime(c) ^ c) ^ d;
      state[i + 2] = a ^ b ^ _xtime(c) ^ (_xtime(d) ^ d);
      state[i + 3] = (_xtime(a) ^ a) ^ b ^ c ^ _xtime(d);
    }
  }
}
