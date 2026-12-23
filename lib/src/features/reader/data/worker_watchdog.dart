/// O vigia dos pedidos ao worker: o prazo de cada pedido enviado e o
/// relógio que o mede. Se o prazo estoura, a supervisão mata o worker e
/// trata como queda durante o pedido. Dart puro (sem `flutter`).
library;

import 'dart:async';

import 'package:galley/src/features/container/domain/epub_book.dart';

/// O relógio dos prazos da supervisão (injetável nos testes).
abstract interface class SupervisorClock {
  /// Um timer que chama [onFire] depois de [after].
  Timer timer(Duration after, void Function() onFire);
}

/// O relógio de verdade (`Timer` do `dart:async`).
final class SystemSupervisorClock implements SupervisorClock {
  /// Cria o relógio.
  const SystemSupervisorClock();

  @override
  Timer timer(Duration after, void Function() onFire) => Timer(after, onFire);
}

/// Os prazos dos pedidos ao worker, contados desde o envio (a espera na
/// fila não conta). `benchmark/tool/content_limits.dart` copia os padrões.
final class WatchdogDeadlines {
  /// Cria os prazos: pedido com capítulo, [base] + [perMiB] por MiB do
  /// XHTML, até [cap]; sem capítulo, [noChapter]; em depuração, o prazo
  /// final (teto incluído) vale ×[debugFactor].
  const WatchdogDeadlines({
    this.base = const Duration(seconds: 15),
    this.perMiB = const Duration(seconds: 4),
    this.cap = const Duration(seconds: 90),
    this.noChapter = const Duration(seconds: 15),
    this.debugFactor = 4,
  });

  /// Parte fixa do prazo de um pedido com capítulo.
  final Duration base;

  /// Acréscimo por MiB (1.048.576 bytes) do XHTML do capítulo.
  final Duration perMiB;

  /// Teto do prazo de um pedido com capítulo.
  final Duration cap;

  /// Prazo de um pedido sem capítulo.
  final Duration noChapter;

  /// Multiplicador do prazo final em depuração (asserts ligados).
  final int debugFactor;

  /// O prazo de um pedido cujo capítulo tem [chapterBytes] bytes (`null`:
  /// pedido sem capítulo).
  Duration of({required int? chapterBytes, required bool debugBuild}) {
    var deadline = noChapter;
    if (chapterBytes != null) {
      final grown =
          base.inMicroseconds +
          perMiB.inMicroseconds * chapterBytes ~/ (1 << 20);
      deadline = Duration(
        microseconds: grown < cap.inMicroseconds ? grown : cap.inMicroseconds,
      );
    }
    return debugBuild ? deadline * debugFactor : deadline;
  }
}

/// `true` com asserts ligados (build de depuração e testes).
bool get isDebugBuild {
  var on = false;
  assert(on = true, 'só liga com asserts');
  return on;
}

/// O tamanho declarado (descomprimido, do diretório central do zip) do
/// documento de cada item do spine de [book], na ordem do spine; 0 se a
/// entrada não existe.
List<int> spineContentSizes(EpubBook book) => [
  for (final item in book.spine.items)
    book.resourceStamp(item.item.path)?.size ?? 0,
];
