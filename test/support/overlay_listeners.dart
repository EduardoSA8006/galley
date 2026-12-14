// Camadas (`PageOverlay`) cujo `repaint` conta os ouvintes ligados, para
// provar que a página desliga exatamente o que ligou.

import 'dart:ui' show Canvas, Size, VoidCallback;

import 'package:flutter/foundation.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';

/// Os `Listenable` que um [CountingOverlay] já devolveu e quantos ouvintes
/// seguem ligados neles.
final class ListenerLedger {
  final List<CountingListenable> _issued = [];

  /// Quantas vezes o `repaint` foi lido.
  int get reads => _issued.length;

  /// Ouvintes ligados agora, somando todos os `Listenable` devolvidos.
  int get live => _issued.fold(0, (n, l) => n + l._listeners.length);

  /// Avisa os ouvintes de todos os `Listenable` devolvidos.
  void notify() {
    for (final l in _issued) {
      for (final f in List.of(l._listeners)) {
        f();
      }
    }
  }
}

/// `Listenable` que guarda os ouvintes; `removeListener` só tira o que este
/// objeto recebeu.
final class CountingListenable implements Listenable {
  CountingListenable._(ListenerLedger ledger) {
    ledger._issued.add(this);
  }

  final List<VoidCallback> _listeners = [];

  @override
  void addListener(VoidCallback listener) => _listeners.add(listener);

  @override
  void removeListener(VoidCallback listener) => _listeners.remove(listener);
}

/// Camada que conta as pinturas. Com [fresh], o `repaint` devolve um
/// `Listenable` novo a cada leitura (getter que não guarda); senão, sempre
/// o mesmo.
final class CountingOverlay extends PageOverlay {
  CountingOverlay({required this.fresh}) {
    if (!fresh) _stable = CountingListenable._(ledger);
  }

  final bool fresh;
  final ListenerLedger ledger = ListenerLedger();
  CountingListenable? _stable;
  int paints = 0;

  @override
  Listenable get repaint => _stable ?? CountingListenable._(ledger);

  @override
  void paint(Canvas canvas, Size pageSize, PageGeometry geometry) {
    paints++;
  }
}
