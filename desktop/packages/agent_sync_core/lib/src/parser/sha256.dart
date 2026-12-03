import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Minimal pure-Dart SHA-256 implementation (no external `package:crypto`
/// dependency) used for Cursor `.mdc` `render-sha256` / `source-sha256` parity
/// with `lib/sync.sh` `sha256_file_12`.
class PureSha256 {
  PureSha256._();

  static final List<int> _primes = _firstPrimes(64);
  static final Uint32List _hInit = Uint32List.fromList(
    _primes.take(8).map((p) => _fracBits(math.pow(p.toDouble(), 1 / 2))).toList(),
  );
  static final Uint32List _k = Uint32List.fromList(
    _primes.map((p) => _fracBits(math.pow(p.toDouble(), 1 / 3))).toList(),
  );

  static String hex(List<int> bytes) {
    final digest = digestBytes(bytes);
    final sb = StringBuffer();
    for (final b in digest) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static String hex12(List<int> bytes) => hex(bytes).substring(0, 12);

  static String stringHex12(String content) => hex12(utf8.encode(content));

  static Uint8List digestBytes(List<int> input) {
    final msgLen = input.length;
    final bitLen = msgLen * 8;
    // Pad with 0x80, zeros, and 64-bit big-endian length to multiple of 64 bytes.
    final padZeros = (56 - (msgLen + 1) % 64 + 64) % 64;
    final totalLen = msgLen + 1 + padZeros + 8;
    final padded = Uint8List(totalLen);
    padded.setRange(0, msgLen, input);
    padded[msgLen] = 0x80;

    final bd = ByteData.sublistView(padded);
    final highBits = bitLen ~/ 0x100000000;
    final lowBits = bitLen & 0xFFFFFFFF;
    bd.setUint32(totalLen - 8, highBits, Endian.big);
    bd.setUint32(totalLen - 4, lowBits, Endian.big);

    final h = Uint32List.fromList(_hInit);
    final w = Uint32List(64);

    for (var offset = 0; offset < totalLen; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4, Endian.big);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }

      var a = h[0];
      var b = h[1];
      var c = h[2];
      var d = h[3];
      var e = h[4];
      var f = h[5];
      var g = h[6];
      var hh = h[7];

      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
        final temp1 = (hh + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xFFFFFFFF;

        hh = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xFFFFFFFF;
      }

      h[0] = (h[0] + a) & 0xFFFFFFFF;
      h[1] = (h[1] + b) & 0xFFFFFFFF;
      h[2] = (h[2] + c) & 0xFFFFFFFF;
      h[3] = (h[3] + d) & 0xFFFFFFFF;
      h[4] = (h[4] + e) & 0xFFFFFFFF;
      h[5] = (h[5] + f) & 0xFFFFFFFF;
      h[6] = (h[6] + g) & 0xFFFFFFFF;
      h[7] = (h[7] + hh) & 0xFFFFFFFF;
    }

    final out = Uint8List(32);
    final outView = ByteData.sublistView(out);
    for (var i = 0; i < 8; i++) {
      outView.setUint32(i * 4, h[i], Endian.big);
    }
    return out;
  }

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

  static int _fracBits(num value) {
    final frac = value.toDouble() - value.floorToDouble();
    return (frac * 4294967296.0).floor() & 0xFFFFFFFF;
  }

  static List<int> _firstPrimes(int count) {
    final result = <int>[];
    var candidate = 2;
    while (result.length < count) {
      var isPrime = true;
      for (var d = 2; d * d <= candidate; d++) {
        if (candidate % d == 0) {
          isPrime = false;
          break;
        }
      }
      if (isPrime) result.add(candidate);
      candidate++;
    }
    return result;
  }
}
