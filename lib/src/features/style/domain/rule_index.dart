import 'package:meta/meta.dart';

import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import 'css_value.dart' show asciiLower;
import 'stylesheet.dart';

/// Quantos índices das regras de uma folha padrão foram montados.
@visibleForTesting
int userAgentIndexBuilds = 0;

/// Balde de uma regra no [RuleIndex]: a parte mais à direita do sujeito que
/// todo elemento casado precisa ter (spec §8.3).
enum RuleBucket {
  /// `#id` no sujeito.
  id,

  /// `.classe` no sujeito (sem id).
  className,

  /// Nome de tipo no sujeito (sem id nem classe).
  type,

  /// Nenhum dos anteriores: candidata para todo elemento.
  universal,
}

/// Uma regra no índice, com a origem e o balde.
final class IndexedRule {
  /// Cria a regra indexada; [userAgent] é a origem (folha padrão ou
  /// editora).
  IndexedRule(this.rule, {required this.userAgent}) : bucket = _bucketOf(rule);

  /// A regra.
  final StyleRule rule;

  /// Se vem da folha padrão (origem do agente).
  final bool userAgent;

  /// O balde.
  final RuleBucket bucket;

  static RuleBucket _bucketOf(StyleRule rule) {
    final s = rule.selector;
    if (s.rightmostId != null) return RuleBucket.id;
    if (s.rightmostClass != null) return RuleBucket.className;
    if (s.rightmostType != null) return RuleBucket.type;
    return RuleBucket.universal;
  }
}

/// Índice de regras por balde (id → classe → tipo → universal), sem
/// depender de documento: as chaves são as strings da folha.
///
/// A posição de cada regra em [rules] é a sua ordem na cascata (folha
/// padrão primeiro, depois as folhas da editora em ordem). Ligue a um
/// documento com [bind].
final class RuleIndex {
  /// Indexa [rules], na ordem da cascata. As condições (`@media`) já devem
  /// ter sido avaliadas por quem chama.
  ///
  /// Com [base], o índice é uma camada sobre ela: as regras de [base] vêm
  /// primeiro na cascata (posições `0..base.rules.length - 1`) e as de
  /// [rules] depois. A [base] não é copiada nem alterada, então um mesmo
  /// índice da folha padrão serve de base para todos os capítulos.
  RuleIndex(List<IndexedRule> rules, {RuleIndex? base})
    : _base = base,
      rules = base == null
          ? List.unmodifiable(rules)
          : List.unmodifiable([...base.rules, ...rules]) {
    final offset = base?.rules.length ?? 0;
    for (var j = 0; j < rules.length; j++) {
      final r = rules[j];
      final i = j + offset;
      final s = r.rule.selector;
      switch (r.bucket) {
        case RuleBucket.id:
          (_byId[s.rightmostId!] ??= []).add(i);
        case RuleBucket.className:
          (_byClass[s.rightmostClass!] ??= []).add(i);
        case RuleBucket.type:
          // Ruling F4: a chave é o nome sem caixa; o nome exato fica na
          // regra para os elementos fora do XHTML.
          (_byType[asciiLower(s.rightmostType!)] ??= []).add(i);
          _typeCount++;
        case RuleBucket.universal:
          _universal.add(i);
      }
    }
  }

  final RuleIndex? _base;

  /// Regras de tipo desta camada (sem a base).
  int _typeCount = 0;

  static List<int>? _merge(List<int>? a, List<int>? b) =>
      a == null ? b : (b == null ? a : [...a, ...b]);

  /// As regras, na ordem da cascata.
  final List<IndexedRule> rules;

  final Map<String, List<int>> _byId = {};
  final Map<String, List<int>> _byClass = {};
  final Map<String, List<int>> _byType = {};
  final List<int> _universal = [];

  /// Liga o índice à árvore [tree]: as chaves viram ids de token/nome da
  /// árvore, uma vez, e as regras com chave ausente no documento são
  /// descartadas.
  DocumentRuleIndex bind(DocumentTree tree) {
    final base = _base;
    var discarded = 0;
    final byId = <String, List<int>>{};
    void addIds(Map<String, List<int>> m) {
      for (final MapEntry(:key, :value) in m.entries) {
        if (tree.elementById(key) == null) {
          discarded += value.length;
        } else {
          byId[key] = _merge(byId[key], value)!;
        }
      }
    }

    if (base != null) addIds(base._byId);
    addIds(_byId);
    final byClass = List<List<int>?>.filled(tree.tokens.length, null);
    void addClasses(Map<String, List<int>> m) {
      for (final MapEntry(:key, :value) in m.entries) {
        final token = tree.tokens.lookup(key);
        // Um token pode existir só em `epub:type`; aí não há elemento com a
        // classe e as candidatas nunca são pedidas.
        if (token == null || tree.elementsWithClass(key).isEmpty) {
          discarded += value.length;
        } else {
          byClass[token] = _merge(byClass[token], value);
        }
      }
    }

    if (base != null) addClasses(base._byClass);
    addClasses(_byClass);
    final names = tree.names;
    final byName = List<List<int>?>.filled(names.length, null);
    final used = <int>{};
    for (var nameId = 0; nameId < names.length; nameId++) {
      final local = names.localNameOf(nameId);
      final namespace = names.namespaceOf(nameId);
      if (tree.elementsNamed(namespace, local).isEmpty) continue;
      final lower = asciiLower(local);
      final bucket = _merge(base?._byType[lower], _byType[lower]);
      if (bucket == null) continue;
      List<int> hits;
      if (namespace == Namespaces.xhtml) {
        hits = bucket;
      } else {
        hits = [
          for (final i in bucket)
            if (rules[i].rule.selector.rightmostType == local) i,
        ];
        if (hits.isEmpty) continue;
      }
      byName[nameId] = hits;
      used.addAll(hits);
    }
    // Cada regra de tipo está num só balde: as não usadas por nenhum nome
    // do documento são descartadas.
    discarded += (base?._typeCount ?? 0) + _typeCount - used.length;
    final List<int> universal;
    if (base == null || base._universal.isEmpty) {
      universal = _universal;
    } else if (_universal.isEmpty) {
      universal = base._universal;
    } else {
      universal = [...base._universal, ..._universal];
    }
    return DocumentRuleIndex._(
      tree,
      byId,
      byClass,
      byName,
      universal,
      discarded,
    );
  }
}

final Expando<RuleIndex> _userAgentIndexes = Expando();

/// Índice guardado das regras da folha padrão [sheet], montado uma vez por
/// folha (não por capítulo). Nulo quando alguma regra dela tem condição
/// `@media`: aí o índice depende do ambiente e quem chama monta o seu.
///
/// Guardado por identidade da folha: outra folha padrão (outro objeto) tem
/// o seu próprio índice.
RuleIndex? userAgentRuleIndex(StyleSheet sheet) {
  final cached = _userAgentIndexes[sheet];
  if (cached != null) return cached;
  for (final rule in sheet.rules) {
    if (rule.conditions.isNotEmpty) return null;
  }
  userAgentIndexBuilds++;
  return _userAgentIndexes[sheet] = RuleIndex([
    for (final rule in sheet.rules) IndexedRule(rule, userAgent: true),
  ]);
}

/// [RuleIndex] ligado a uma árvore: candidatas por elemento.
final class DocumentRuleIndex {
  DocumentRuleIndex._(
    this._tree,
    this._byId,
    this._byClass,
    this._byName,
    this._universal,
    this.discardedRules,
  );

  final DocumentTree _tree;
  final Map<String, List<int>> _byId;
  final List<List<int>?> _byClass;
  final List<List<int>?> _byName;
  final List<int> _universal;

  /// Quantas regras foram descartadas por chave ausente no documento.
  final int discardedRules;

  /// Acrescenta a [out] as posições (em [RuleIndex.rules]) das regras
  /// candidatas do [element]: as do id, de cada classe, do nome e as
  /// universais. Sem repetição (cada regra está num só balde e as classes
  /// do elemento não se repetem), mas sem ordem garantida.
  void candidatesOf(int element, List<int> out) {
    final tree = _tree;
    if (_byId.isNotEmpty) {
      final id = tree.idOf(element);
      if (id != null) {
        final hits = _byId[id];
        if (hits != null) out.addAll(hits);
      }
    }
    for (final token in tree.classesOf(element)) {
      final hits = _byClass[token];
      if (hits != null) out.addAll(hits);
    }
    final named = _byName[tree.nameOf(element)];
    if (named != null) out.addAll(named);
    out.addAll(_universal);
  }
}
