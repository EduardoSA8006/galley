// FNV-1a: hash não criptográfico, estável entre execuções e plataformas
// nativas (o pacote não roda na web, onde `int` não tem 64 bits).

import 'dart:typed_data';

/// FNV-1a de 32 bits de [bytes], em 8 dígitos hex minúsculos.
String fnv1a32Hex(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// FNV-1a de 64 bits de [bytes], em 16 dígitos hex minúsculos.
String fnv1a64Hex(List<int> bytes) => (Fnv1a64()..addBytes(bytes)).toHex();

/// FNV-1a de 64 bits incremental.
///
/// A multiplicação usa o `int` nativo de 64 bits, que estoura módulo 2^64
/// (é o comportamento do algoritmo). O estado pode ficar negativo quando o
/// bit 63 liga; [toHex] cuida disso.
final class Fnv1a64 {
  /// Cria o hash na base de deslocamento oficial.
  Fnv1a64();

  // 0xcbf29ce484222325 como int de 64 bits com sinal.
  int _hash = -3750763034362895579;

  static const int _prime = 0x100000001b3;

  /// Mistura o byte [b] (só os 8 bits baixos contam).
  void addByte(int b) {
    _hash = (_hash ^ (b & 0xFF)) * _prime;
  }

  /// Mistura os [bytes] em ordem (só os 8 bits baixos de cada um contam).
  void addBytes(List<int> bytes) {
    // Laço indexado sobre `Uint8List` com o estado num `int` local: sem
    // iterador de `List<int>` nem chamada por byte (cerca de 3x mais rápido).
    final view = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    var hash = _hash;
    for (var i = 0; i < view.length; i++) {
      hash = (hash ^ view[i]) * _prime;
    }
    _hash = hash;
  }

  /// Mistura os 32 bits baixos de [v] como 4 bytes little-endian.
  void addUint32(int v) {
    var hash = _hash;
    hash = (hash ^ (v & 0xFF)) * _prime;
    hash = (hash ^ ((v >>> 8) & 0xFF)) * _prime;
    hash = (hash ^ ((v >>> 16) & 0xFF)) * _prime;
    hash = (hash ^ ((v >>> 24) & 0xFF)) * _prime;
    _hash = hash;
  }

  /// Mistura [v] como 8 bytes little-endian (aceita o bit 63 ligado).
  void addUint64(int v) {
    var hash = _hash;
    for (var shift = 0; shift < 64; shift += 8) {
      hash = (hash ^ ((v >>> shift) & 0xFF)) * _prime;
    }
    _hash = hash;
  }

  /// O hash em 16 dígitos hex minúsculos, sem sinal.
  String toHex() {
    // Pelas duas metades: `toRadixString` de um int negativo sairia com sinal.
    final hi = (_hash >>> 32).toRadixString(16).padLeft(8, '0');
    final lo = (_hash & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    return '$hi$lo';
  }
}
