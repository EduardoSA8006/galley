import 'package:meta/meta.dart';

import 'counter_text.dart';
import 'css_value.dart';
import 'matched_document.dart';
import 'properties.dart';

/// Tamanho máximo do texto de um `counters()`, em unidades UTF-16.
const int kMaxCountersLength = 1000;

const int _minValue = -2147483648;
const int _maxValue = 2147483647;

/// Contador do marcador de lista: não é gerado (o marcador tem contagem
/// própria), e `counter(list-item)` dá texto vazio.
const String _listItem = 'list-item';

/// Contadores do CSS com escopo (CSS Lists 3, §4), mantidos em ordem de
/// documento por quem percorre a árvore: [open] ao entrar em cada elemento
/// ou pseudo-elemento que conta, [close] ao sair.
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
        (counters ??= {})[item.name] ??= _Counter();
      }
    }
    return counters == null ? null : CounterState._(counters);
  }

  /// Quantos estados foram criados neste isolate (só com asserts ligados).
  @visibleForTesting
  static int debugCreated = 0;

  final Map<String, _Counter> _counters;

  // Por elemento aberto, os contadores com um nível criado no escopo dele
  // (pelos filhos), a desfazer ao fechá-lo; `null` = nenhum. O primeiro é o
  // escopo da raiz.
  final List<List<_Counter>?> _scopes = [null];

  /// Entra num elemento com `counter-reset` [resets] e `counter-increment`
  /// [increments] (valores calculados; o que não é [CssCounterChanges] não
  /// muda nada).
  void open(CssValue resets, CssValue increments) {
    if (resets is CssCounterChanges) {
      for (final (name, value) in resets.changes) {
        final counter = _counters[name];
        if (counter != null) _reset(counter, value);
      }
    }
    if (increments is CssCounterChanges) {
      for (final (name, by) in increments.changes) {
        final counter = _counters[name];
        if (counter == null) continue;
        if (counter.values.isEmpty) _reset(counter, 0);
        counter.values.last = (counter.values.last + by).clamp(
          _minValue,
          _maxValue,
        );
      }
    }
    _scopes.add(null);
  }

  /// Sai do último elemento aberto.
  void close() {
    final created = _scopes.removeLast();
    if (created == null) return;
    for (final counter in created) {
      counter.values.removeLast();
      counter.scopes.removeLast();
    }
  }

  /// Cria um nível de [counter] no escopo do pai do elemento que entra, ou
  /// troca o valor do que um irmão anterior (ou o próprio) já criou nele.
  void _reset(_Counter counter, int value) {
    final scope = _scopes.length - 1;
    if (counter.scopes.isNotEmpty && counter.scopes.last == scope) {
      counter.values.last = value;
      return;
    }
    counter.values.add(value);
    counter.scopes.add(scope);
    (_scopes[scope] ??= []).add(counter);
  }

  /// Texto de `counter()` ou `counters()` neste ponto. Um contador que não
  /// existe vale 0; o de `counters()` é cortado em [kMaxCountersLength].
  String textOf(ContentCounter item) {
    final values = _counters[item.name]?.values;
    if (values == null || item.style == CssKeywords.none) return '';
    if (values.isEmpty) return counterText(item.style, 0);
    final separator = item.separator;
    if (separator == null) return counterText(item.style, values.last);
    // Todo valor tem ao menos um caractere: o laço dá no máximo
    // [kMaxCountersLength] voltas, por mais fundo que seja o aninhamento.
    final out = StringBuffer();
    for (var i = 0; i < values.length; i++) {
      if (i > 0) out.write(separator);
      out.write(counterText(item.style, values[i]));
      if (out.length > kMaxCountersLength) return _cut(out.toString());
    }
    return out.toString();
  }

  /// [text] em [kMaxCountersLength], sem partir um par substituto.
  static String _cut(String text) {
    const end = kMaxCountersLength;
    final splits = text.codeUnitAt(end - 1) & 0xFC00 == 0xD800;
    return text.substring(0, splits ? end - 1 : end);
  }
}

/// Os níveis abertos de um contador, do mais externo ao mais interno.
final class _Counter {
  /// Valor de cada nível.
  final List<int> values = [];

  /// Escopo (índice em `CounterState._scopes`) em que cada nível foi criado.
  final List<int> scopes = [];
}
