import '../../../../core/diagnostics/work_counter.dart';
import '../../../../core/text/white_space.dart';
import '../models/epub_series.dart';

/// Forma de comparação de nomes: sem caixa, espaço colapsado e sem pontuação
/// final.
String _nameKey(String name) {
  final s = collapseRegExpSpace(name.trim().toLowerCase());
  var end = s.length;
  while (end > 0 && _isTrailing(s.codeUnitAt(end - 1))) {
    end--;
  }
  return s.substring(0, end);
}

/// `[\s.,;:!?…]`.
bool _isTrailing(int c) =>
    isRegExpSpace(c) ||
    switch (c) {
      0x2E || 0x2C || 0x3B || 0x3A || 0x21 || 0x3F || 0x2026 => true,
      _ => false,
    };

EpubCollectionType _typeOf(String? raw) {
  switch (raw?.trim().toLowerCase()) {
    case 'series':
      return EpubCollectionType.series;
    case 'set':
      return EpubCollectionType.set;
    default:
      return EpubCollectionType.unspecified;
  }
}

/// `1.0` vira `1`; `1.5` fica `1.5`.
String _formatPosition(double p) =>
    p == p.truncateToDouble() && p.abs() < 1e15 ? p.toInt().toString() : '$p';

/// Posição numérica de [raw]; `NaN` e infinitos não valem (quebrariam `==`).
double? _position(String? raw) {
  final p = double.tryParse(raw?.trim() ?? '');
  return p != null && p.isFinite ? p : null;
}

EpubSeries _fromEpub3(EpubRawSeries r) {
  final label = r.rawPosition?.trim();
  return EpubSeries(
    name: r.name,
    position: _position(label),
    positionLabel: label == null || label.isEmpty ? null : label,
    type: _typeOf(r.rawType),
    source: EpubSeriesSource.epub3,
    id: r.id,
    parentId: r.parentId,
  );
}

EpubSeries _fromCalibre(EpubRawSeries r) {
  final position = _position(r.rawPosition);
  return EpubSeries(
    name: r.name,
    position: position,
    positionLabel: position == null ? null : _formatPosition(position),
    type: EpubCollectionType.series,
    source: EpubSeriesSource.calibre,
    id: r.id,
    parentId: r.parentId,
  );
}

/// Reconcilia as fontes cruas de série em coleções (spec §8.5, regras 1 a 4 e
/// 6).
///
/// Coleções EPUB 3 vêm primeiro; um `calibre:series` de mesmo nome (sem caixa,
/// com espaço colapsado e sem pontuação final) funde-se a uma delas (`series`
/// antes de `unspecified`; nunca a um `set`, que o faria herdar `set`), com o
/// nome e a posição do EPUB 3 (ou a do Calibre, se faltar). Dois
/// `calibre:series` de mesmo nome viram um. Nomes diferentes ficam os dois.
/// Título `collection` só vale sem nenhuma das duas fontes. Posições `NaN` ou
/// infinitas são descartadas (o rótulo do EPUB 3 fica).
///
/// [debugWork] recebe as séries examinadas.
///
/// `conflict` indica posições divergentes ou nomes diferentes entre EPUB 3 e
/// Calibre.
({List<EpubSeries> collections, bool conflict}) reconcileSeries(
  List<EpubRawSeries> raw, {
  WorkCounter? debugWork,
}) {
  final epub3 = [
    for (final r in raw)
      if (r.source == EpubSeriesSource.epub3) _fromEpub3(r),
  ];
  final calibre = [
    for (final r in raw)
      if (r.source == EpubSeriesSource.calibre) _fromCalibre(r),
  ];

  if (epub3.isEmpty && calibre.isEmpty) {
    return (
      collections: List.unmodifiable([
        for (final r in raw)
          if (r.source == EpubSeriesSource.titleCollection)
            EpubSeries(
              name: r.name,
              type: EpubCollectionType.series,
              source: EpubSeriesSource.titleCollection,
              id: r.id,
              parentId: r.parentId,
            ),
      ]),
      conflict: false,
    );
  }

  var conflict = false;
  final merged = List<EpubSeries>.of(epub3);
  // A primeira posição em [merged] de cada nome, por origem e tipo. Fundir
  // não muda o nome nem o tipo, então os mapas não precisam ser refeitos.
  final seriesAt = <String, int>{};
  final unspecifiedAt = <String, int>{};
  final setAt = <String, int>{};
  final calibreAt = <String, int>{};
  if (calibre.isNotEmpty) {
    for (final (i, e) in epub3.indexed) {
      assert(debugWork == null || debugWork.add(1));
      final at = switch (e.type) {
        EpubCollectionType.series => seriesAt,
        EpubCollectionType.unspecified => unspecifiedAt,
        EpubCollectionType.set => setAt,
      };
      at.putIfAbsent(_nameKey(e.name), () => i);
    }
  }

  for (final c in calibre) {
    assert(debugWork == null || debugWork.add(1));
    final key = _nameKey(c.name);
    // Um `set` não recebe o Calibre: herdaria `set` e sumiria de `series`.
    final i = seriesAt[key] ?? unspecifiedAt[key];
    if (i == null) {
      // Calibre repetido com o mesmo nome: funde com o anterior.
      final j = calibreAt[key];
      if (j != null) {
        final e = merged[j];
        if (e.positionLabel == null) {
          merged[j] = c;
        } else if (c.position != null && e.position != c.position) {
          conflict = true;
        }
        continue;
      }
      calibreAt[key] = merged.length;
      merged.add(c);
      if (epub3.isNotEmpty && !setAt.containsKey(key)) conflict = true;
      continue;
    }
    final e = merged[i];
    final useCalibre = e.positionLabel == null;
    if (!useCalibre &&
        e.position != null &&
        c.position != null &&
        e.position != c.position) {
      conflict = true;
    }
    merged[i] = EpubSeries(
      name: e.name,
      position: useCalibre ? c.position : e.position,
      positionLabel: useCalibre ? c.positionLabel : e.positionLabel,
      type: e.type,
      source: EpubSeriesSource.epub3AndCalibre,
      id: e.id,
      parentId: e.parentId,
    );
  }
  return (collections: List.unmodifiable(merged), conflict: conflict);
}

/// A série principal entre as [collections] (spec §8.5, regra 5): a primeira
/// `series`; senão a primeira `unspecified` de topo (sem `parentId`). Nunca um
/// `set`.
EpubSeries? pickSeries(List<EpubSeries> collections) {
  for (final c in collections) {
    if (c.type == EpubCollectionType.series) return c;
  }
  for (final c in collections) {
    if (c.type == EpubCollectionType.unspecified && c.parentId == null) {
      return c;
    }
  }
  return null;
}
