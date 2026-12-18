/// Contagem por identidade da janela de memória (parágrafo → páginas vivas
/// que o mostram). Interno: não é exportado pelo pacote.
library;

import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Contagem por identidade, em endereçamento aberto com sondagem linear e
/// remoção por deslocamento para trás (sem lápides).
///
/// Não é um `Map.identity()`: cada página presa e solta põe e tira os
/// parágrafos dela, e no mapa da VM as remoções deixam lápides que obrigam a
/// refazer a tabela (alocando e reinserindo os vivos) a cada poucas
/// páginas; no paginado, isso custava mais que a contagem em si. Aqui
/// remover não deixa resto.
///
/// Memória: a tabela cresce (ocupação ≤ ½) e não encolhe enquanto tem
/// entradas, então guarda o tamanho do pico (ex.: o capítulo inteiro preso
/// na rolagem); volta ao mínimo quando esvazia.
@internal
class IdentityRefCounts {
  /// Capacidade mínima (e inicial) da tabela.
  static const int minCapacity = 256;

  List<Object?> _keys = List.filled(minCapacity, null);
  Int32List _hashes = Int32List(minCapacity);
  Int32List _counts = Int32List(minCapacity);
  int _length = 0;

  /// Chaves com contagem.
  int get length => _length;

  /// Capacidade atual da tabela.
  @visibleForTesting
  int get capacity => _keys.length;

  /// Hash de [key]; os testes trocam para forçar colisões.
  @visibleForTesting
  int hashOf(Object key) => identityHashCode(key);

  /// Lugar de [key], ou o vazio onde ela entraria.
  int _slot(Object key, int hash) {
    final keys = _keys;
    final mask = keys.length - 1;
    var i = hash & mask;
    while (true) {
      final k = keys[i];
      if (k == null || identical(k, key)) return i;
      i = (i + 1) & mask;
    }
  }

  /// [key] tem contagem.
  bool contains(Object key) => _keys[_slot(key, hashOf(key))] != null;

  /// Contagem de [key] (0 sem entrada).
  int countOf(Object key) {
    final i = _slot(key, hashOf(key));
    return _keys[i] == null ? 0 : _counts[i];
  }

  /// Soma 1 à contagem de [key].
  void increment(Object key) {
    final hash = hashOf(key);
    final i = _slot(key, hash);
    if (_keys[i] != null) {
      _counts[i]++;
      return;
    }
    _keys[i] = key;
    _hashes[i] = hash;
    _counts[i] = 1;
    if (++_length * 2 > _keys.length) _grow();
  }

  /// Tira 1 da contagem de [key]; em 0, a entrada sai. [StateError] se
  /// [key] não tem contagem (soltar o que não foi contado corromperia a
  /// tabela).
  void decrement(Object key) {
    final i = _slot(key, hashOf(key));
    if (_keys[i] == null) {
      throw StateError('contagem sem entrada: $key');
    }
    if (--_counts[i] == 0) _removeAt(i);
  }

  void _removeAt(int hole) {
    if (_length == 1 && _keys.length > minCapacity) {
      _keys = List.filled(minCapacity, null);
      _hashes = Int32List(minCapacity);
      _counts = Int32List(minCapacity);
      _length = 0;
      return;
    }
    final keys = _keys;
    final mask = keys.length - 1;
    _free(hole);
    _length--;
    var i = hole;
    var j = hole;
    while (true) {
      j = (j + 1) & mask;
      final k = keys[j];
      if (k == null) return;
      // A entrada em j pode ir para o buraco em i se o lugar ideal dela não
      // está (circularmente) em (i, j].
      final ideal = _hashes[j] & mask;
      final stays = i <= j ? ideal > i && ideal <= j : ideal > i || ideal <= j;
      if (stays) continue;
      keys[i] = k;
      _hashes[i] = _hashes[j];
      _counts[i] = _counts[j];
      _free(j);
      i = j;
    }
  }

  /// Libera a casa [i] (sem chave nem contagem velha).
  void _free(int i) {
    _keys[i] = null;
    _hashes[i] = 0;
    _counts[i] = 0;
  }

  void _grow() {
    final oldKeys = _keys;
    final oldHashes = _hashes;
    final oldCounts = _counts;
    final capacity = oldKeys.length * 2;
    _keys = List.filled(capacity, null);
    _hashes = Int32List(capacity);
    _counts = Int32List(capacity);
    final mask = capacity - 1;
    for (var n = 0; n < oldKeys.length; n++) {
      final k = oldKeys[n];
      if (k == null) continue;
      var i = oldHashes[n] & mask;
      while (_keys[i] != null) {
        i = (i + 1) & mask;
      }
      _keys[i] = k;
      _hashes[i] = oldHashes[n];
      _counts[i] = oldCounts[n];
    }
  }
}
