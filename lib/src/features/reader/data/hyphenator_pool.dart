import 'dart:isolate';

import '../../layout/data/hyphenation/hyphenation_catalog.dart';
import '../../layout/domain/hyphenation.dart';

/// Monta os hifenizadores (tries) fora do isolate raiz e os reaproveita no
/// processo.
///
/// [ensure] prepara os idiomas antes do layout; [lookup] serve de
/// `HyphenatorLookup`. Uma chave conhecida que não foi preparada é montada
/// na hora (rede de segurança) e contada em [syncBuilds]. Uma chave cuja
/// montagem falhou no [ensure] fica sem hifenizador ([lookup] devolve
/// `null`, sem montar no quadro) até um [ensure] seguinte dar certo.
final class HyphenatorPool {
  /// Cria o pool; [build] monta o hifenizador de uma chave de padrões e,
  /// por padrão, roda num isolate (`Isolate.run`).
  HyphenatorPool({Future<Hyphenator?> Function(String key)? build})
    : _build = build ?? _buildInIsolate;

  /// O pool do processo (um por processo: quem monta o paginador usa
  /// este).
  static final HyphenatorPool process = HyphenatorPool();

  final Future<Hyphenator?> Function(String key) _build;

  /// Cache do processo = o [HyphenationCatalog] (fonte única).

  /// Montagens em andamento, para não duplicar pedidos concorrentes.
  final Map<String, Future<void>> _pending = {};

  /// Chaves cuja última montagem falhou.
  final Set<String> _failed = {};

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
        if (HyphenationCatalog.peek(key) == null) _pending[key] ??= _make(key),
    ]);
  }

  Future<void> _make(String key) async {
    try {
      final h = await _build(key);
      if (h != null) HyphenationCatalog.adopt(key, h);
      _failed.remove(key);
    } on Object {
      _failed.add(key);
      rethrow;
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
    final cached = HyphenationCatalog.peek(key);
    if (cached != null) return cached;
    if (_failed.contains(key)) return null;
    _syncBuilds++;
    HyphenationCatalog.adopt(key, HyphenationCatalog.buildForKey(key));
    return HyphenationCatalog.peek(key);
  }
}
