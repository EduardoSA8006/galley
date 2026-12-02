/// Cache de layout por capítulo (spec §8.6; Task 13): para cada
/// configuração que afeta o layout de um capítulo, as páginas dele no
/// índice — as posições de leitura e as faixas mostradas (Ruling T12 modelo
/// de posição) —, para que voltar a uma configuração já vista não meça o
/// capítulo de novo.
library;

import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/layout_config.dart';

/// Configurações guardadas por capítulo (a menos usada sai).
const int kChapterCacheEntries = 4;

/// Chave do layout de um capítulo (igualdade por valor): o hash do estilo
/// que afeta o layout (`layoutStyleHash` — o tema fica de fora), o tamanho
/// da página, o modo e o hash do resto da configuração (margens efetivas do
/// capítulo — F-09 —, fontes de reserva e o que o modo acrescenta).
final class ChapterLayoutKey {
  /// Cria a chave.
  ChapterLayoutKey({
    required this.styleHash,
    required this.width,
    required this.height,
    required this.mode,
    required this.configHash,
  });

  /// `layoutStyleHash` do estilo do capítulo.
  final int styleHash;

  /// Largura da página.
  final double width;

  /// Altura da página (da faixa, na rolagem).
  final double height;

  /// Modo de leitura.
  final ReadingMode mode;

  /// Hash do resto da configuração que muda o layout do capítulo.
  final int configHash;

  @override
  bool operator ==(Object other) =>
      other is ChapterLayoutKey &&
      other.styleHash == styleHash &&
      other.width == width &&
      other.height == height &&
      other.mode == mode &&
      other.configHash == configHash;

  @override
  int get hashCode => Object.hash(styleHash, width, height, mode, configHash);

  @override
  String toString() =>
      'ChapterLayoutKey(estilo $styleHash, $width×$height, ${mode.name}, '
      'config $configHash)';
}

/// As páginas de um capítulo terminado, como o índice as guarda: a posição
/// de leitura de cada página (nó e deslocamento) e as faixas mostradas
/// (nó e deslocamento do fim, página local), mais a menor posição mostrada.
///
/// Os arranjos são do índice e não mudam depois que o capítulo termina
/// (um capítulo que recomeça ganha arranjos novos), então são
/// compartilhados entre o índice e o cache sem cópia.
final class ChapterPages {
  /// Cria o instantâneo.
  const ChapterPages({
    required this.pageCount,
    required this.startNodes,
    required this.startOffsets,
    required this.runNodes,
    required this.runEnds,
    required this.runPages,
    required this.headNode,
    required this.headOffset,
    this.simple = false,
    this.scrollExtent = 0,
  });

  /// Páginas do capítulo.
  final int pageCount;

  /// Nó da posição de leitura de cada página.
  final Int32List startNodes;

  /// Deslocamento da posição de leitura de cada página.
  final Int32List startOffsets;

  /// Nó do fim de cada faixa.
  final Int32List runNodes;

  /// Deslocamento do fim de cada faixa.
  final Int32List runEnds;

  /// Página local de cada faixa.
  final Int32List runPages;

  /// Menor posição mostrada (nó).
  final int headNode;

  /// Menor posição mostrada (deslocamento).
  final int headOffset;

  /// As páginas vieram do layout simples (erro interno): o refazer também
  /// vem dele.
  final bool simple;

  /// Rolagem: extensão (px) da faixa do capítulo.
  final double scrollExtent;

  /// Posição de leitura da página local [local].
  ({int node, int offset}) startOf(int local) =>
      (node: startNodes[local], offset: startOffsets[local]);
}

/// Cache das páginas de **um** capítulo: até [kChapterCacheEntries]
/// configurações, descartando a menos usada (LRU).
final class ChapterCache {
  /// Entradas, da menos para a mais recentemente usada.
  final List<(ChapterLayoutKey, ChapterPages)> _entries = [];

  /// Configurações guardadas.
  int get length => _entries.length;

  /// As páginas guardadas para [k] (que passa a ser a mais recente), ou
  /// `null`.
  ChapterPages? lookup(ChapterLayoutKey k) {
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.$1 == k) {
        if (i != _entries.length - 1) {
          _entries
            ..removeAt(i)
            ..add(e);
        }
        return e.$2;
      }
    }
    return null;
  }

  /// Guarda [pages] para [k] (substitui a entrada de [k]; acima do limite,
  /// a menos usada sai).
  void store(ChapterLayoutKey k, ChapterPages pages) {
    _entries
      ..removeWhere((e) => e.$1 == k)
      ..add((k, pages));
    while (_entries.length > kChapterCacheEntries) {
      _entries.removeAt(0);
    }
  }

  /// Esquece tudo.
  void clear() => _entries.clear();
}
