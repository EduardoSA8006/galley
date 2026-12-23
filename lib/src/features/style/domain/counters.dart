import 'package:meta/meta.dart';

import 'counter_text.dart';
import 'css_value.dart';
import 'matched_document.dart';
import 'properties.dart';

/// Tamanho máximo, em unidades UTF-16, da soma dos textos que um `content`
/// gera com `counter()`, `counters()`, aspas e `attr()` repetido.
const int kMaxGeneratedLength = 1000;

/// Quantos contadores um capítulo acompanha, na ordem em que os `content`
/// os citam; os demais valem 0. Limita o custo por elemento.
const int kMaxCounters = 256;

const int _minValue = -2147483648;
const int _maxValue = 2147483647;

/// Contador do marcador de lista: não é gerado (o marcador tem contagem
/// própria), e `counter(list-item)` dá texto vazio.
const String _listItem = 'list-item';

/// Contadores do CSS com escopo (CSS Lists 3, §4), mantidos em ordem de
/// documento por quem percorre a árvore: [open] (ou [openTransparent]) ao
/// entrar em cada elemento ou pseudo-elemento, [close] ao sair.
///
/// Um contador vive no elemento que o cria, nos descendentes e nos irmãos
/// seguintes: é criado no escopo do **pai** e some quando o pai fecha. Só
/// os nomes citados em algum `content` são acompanhados.
final class CounterState {
  CounterState._(this._counters) {
    assert(() {
      debugCreated++;
      return true;
    }(), 'só conta');
  }

  /// O estado para um documento com os conjuntos [sets], ou `null` se
  /// nenhum `content` deles cita um contador: a folha padrão muda contadores
  /// em toda lista, então só o uso diz se vale a pena contar.
  static CounterState? forSets(List<CascadedValues> sets) {
    Map<String, _Counter>? counters;
    for (final set in sets) {
      final content = set.valueOf(PropertyId.content);
      if (content is! CssContent) continue;
      for (final item in content.items) {
        if (item is! ContentCounter || item.name == _listItem) continue;
        counters ??= {};
        if (counters.length == kMaxCounters) break;
        counters[item.name] ??= _Counter();
      }
    }
    return counters == null ? null : CounterState._(counters);
  }

  /// Quantos estados foram criados neste isolate (só com asserts ligados).
  @visibleForTesting
  static int debugCreated = 0;

  /// Quantas mudanças de contador foram lidas das listas do CSS ou
  /// aplicadas neste isolate (só com asserts ligados).
  @visibleForTesting
  static int debugChanges = 0;

  final Map<String, _Counter> _counters;

  // Por elemento aberto, o escopo dos filhos dele; o primeiro é o da raiz.
  final List<_Scope> _scopes = [_Scope()];

  // As mudanças já filtradas de cada valor de `counter-reset` e
  // `counter-increment`, por identidade: os estilos são internados, então
  // há poucos valores, e uma lista longa é lida uma vez, não por elemento.
  final Map<CssCounterChanges, List<(_Counter, int)>> _resets = Map.identity();
  final Map<CssCounterChanges, List<(_Counter, int)>> _increments =
      Map.identity();

  /// Entra num elemento com `counter-reset` [resets] e `counter-increment`
  /// [increments] (valores calculados; o que não é [CssCounterChanges] não
  /// muda nada).
  void open(CssValue resets, CssValue increments) {
    if (resets is CssCounterChanges) {
      final changes = _resets[resets] ??= _tracked(resets, sum: false);
      for (final (counter, value) in changes) {
        _reset(counter, value);
      }
      assert(_countChanges(changes.length), 'só conta');
    }
    if (increments is CssCounterChanges) {
      final changes = _increments[increments] ??= _tracked(
        increments,
        sum: true,
      );
      for (final (counter, by) in changes) {
        if (counter.values.isEmpty) _reset(counter, 0);
        counter.values.last = (counter.values.last + by).clamp(
          _minValue,
          _maxValue,
        );
      }
      assert(_countChanges(changes.length), 'só conta');
    }
    _scopes.add(_Scope());
  }

  /// Entra num elemento sem caixa mas com filhos (`display: contents`): ele
  /// não muda contadores (CSS Lists 3, §4.5), e o que os filhos criam fica
  /// no escopo do pai dele, como se o elemento não existisse (WPT
  /// `css/css-lists/counter-order-display-contents.html`).
  void openTransparent() => _scopes.add(_scopes.last);

  /// Sai do último elemento aberto.
  void close() {
    final scope = _scopes.removeLast();
    if (identical(scope, _scopes.last)) return; // `openTransparent`
    for (final counter in scope.created) {
      counter.values.removeLast();
      counter.scopes.removeLast();
    }
  }

  /// As mudanças de [value] nos contadores acompanhados, uma por contador:
  /// a última ou, com [sum], a soma.
  List<(_Counter, int)> _tracked(CssCounterChanges value, {required bool sum}) {
    final changes = <_Counter, int>{};
    for (final (name, n) in value.changes) {
      final counter = _counters[name];
      if (counter == null) continue;
      changes[counter] = sum ? (changes[counter] ?? 0) + n : n;
    }
    assert(_countChanges(value.changes.length), 'só conta');
    return [for (final e in changes.entries) (e.key, e.value)];
  }

  static bool _countChanges(int count) {
    debugChanges += count;
    return true;
  }

  /// Cria um nível de [counter] no escopo do pai do elemento que entra, ou
  /// troca o valor do que um irmão anterior (ou o próprio) já criou nele.
  void _reset(_Counter counter, int value) {
    final scope = _scopes.last;
    if (counter.scopes.isNotEmpty && identical(counter.scopes.last, scope)) {
      counter.values.last = value;
      return;
    }
    counter.values.add(value);
    counter.scopes.add(scope);
    if (scope.created.isEmpty) scope.created = [];
    scope.created.add(counter);
  }

  /// Texto de `counter()` ou `counters()` neste ponto, com no máximo [max]
  /// unidades. Um contador que não existe vale 0 (e não é criado).
  String textOf(ContentCounter item, int max) {
    if (max <= 0 || item.style == CssKeywords.none || item.name == _listItem) {
      return '';
    }
    final values = _counters[item.name]?.values ?? const <int>[];
    if (values.isEmpty) return counterText(item.style, 0);
    var separator = item.separator;
    if (separator == null) {
      return cutText(counterText(item.style, values.last), max);
    }
    if (separator.length > max) separator = separator.substring(0, max);
    // Todo valor tem ao menos um caractere: o laço dá no máximo [max]
    // voltas, por mais fundo que seja o aninhamento.
    final out = StringBuffer();
    for (var i = 0; i < values.length && out.length <= max; i++) {
      if (i > 0) out.write(separator);
      out.write(counterText(item.style, values[i]));
    }
    return cutText(out.toString(), max);
  }
}

/// [text] em até [max] unidades UTF-16, sem partir um par substituto.
String cutText(String text, int max) {
  if (text.length <= max) return text;
  if (max <= 0) return '';
  final splits = text.codeUnitAt(max - 1) & 0xFC00 == 0xD800;
  return text.substring(0, splits ? max - 1 : max);
}

/// O escopo dos filhos de um elemento.
final class _Scope {
  /// Os contadores com um nível criado neste escopo, a desfazer ao fechá-lo.
  List<_Counter> created = const [];
}

/// Os níveis abertos de um contador, do mais externo ao mais interno.
final class _Counter {
  /// Valor de cada nível.
  final List<int> values = [];

  /// Escopo em que cada nível foi criado.
  final List<_Scope> scopes = [];
}
