import 'dart:isolate';

import '../../layout/data/hyphenation/hyphenation_catalog.dart';
import '../../layout/domain/hyphenation.dart';

/// Monta os hifenizadores (tries) fora do isolate raiz e os reaproveita no
/// processo.
///
/// [ensure] prepara os idiomas antes do layout; [lookup] serve de
/// `HyphenatorLookup`. Uma chave conhecida que não foi preparada é montada
/// na hora (rede de segurança) e contada em [syncBuilds].
final class HyphenatorPool {
  /// Cria o pool; [build] monta o hifenizador de uma chave de padrões e,
  /// por padrão, roda num isolate (`Isolate.run`).
  HyphenatorPool({Future<Hyphenator?> Function(String key)? build})
    : _build = build ?? _buildInIsolate;

  final Future<Hyphenator?> Function(String key) _build;

  /// Chave → hifenizador montado. O pool é pensado como único por processo;
  /// o catálogo também recebe cada um (`adopt`).
  final Map<String, Hyphenator> _cache = {};

  /// Montagens em andamento, para não duplicar pedidos concorrentes.
  final Map<String, Future<void>> _pending = {};

  int _syncBuilds = 0;

  /// Quantas montagens síncronas (rede de segurança) este pool fez.
  int get syncBuilds => _syncBuilds;

  static Future<Hyphenator?> _buildInIsolate(String key) =>
      Isolate.run(() => HyphenationCatalog.buildForKey(key));

  /// Garante a montagem dos idiomas de [languageTags] (os sem padrões são
  /// ignorados); etiquetas da mesma chave montam uma vez.
  Future<void> ensure(Iterable<String> languageTags) async {
    final keys = <String>{
      for (final t in languageTags) ?HyphenationCatalog.patternKeyOf(t),
    };
    await Future.wait([
      for (final key in keys)
        if (!_cache.containsKey(key)) _pending[key] ??= _make(key),
    ]);
  }

  Future<void> _make(String key) async {
    try {
      final h = await _build(key);
      if (h != null) {
        HyphenationCatalog.adopt(key, h);
        _cache[key] = h;
      }
    } finally {
      _pending.remove(key);
    }
  }

  /// Hifenizador para [tag], ou `null` sem padrões.
  ///
  /// Se a chave é conhecida mas ainda não montada, monta aqui mesmo.
  Hyphenator? lookup(String tag) {
    final key = HyphenationCatalog.patternKeyOf(tag);
    if (key == null) return null;
    final cached = _cache[key];
    if (cached != null) return cached;
    _syncBuilds++;
    final h = HyphenationCatalog.buildForKey(key);
    HyphenationCatalog.adopt(key, h);
    return _cache[key] = h;
  }
}
