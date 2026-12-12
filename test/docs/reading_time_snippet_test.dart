// A receita de tempo de leitura ativa mora em doc/snippets; importar por
// caminho relativo é a forma de exercitá-la, como em snippets_test.dart.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

import '../../doc/snippets/reading_time.dart';

const _position = DocumentPosition(0, 0, 0, href: 'a.xhtml');

/// Controller mínimo: só `events` e `value`; o resto lança.
class _FakeController implements GalleyController {
  _FakeController({
    this.status = const ReaderReady(),
    this.resumePosition = _position,
  });

  final ReaderStatus status;
  final DocumentPosition? resumePosition;
  final StreamController<ReaderEvent> _events = StreamController.broadcast();

  @override
  Stream<ReaderEvent> get events => _events.stream;

  @override
  ReaderState get value =>
      ReaderState(status: status, resumePosition: resumePosition);

  Future<void> close() => _events.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

PageChanged _page(PageChangeOrigin origin) =>
    PageChanged(origin: origin, page: 1, position: _position);

void main() {
  late _FakeController controller;
  late Duration now;
  late List<(Duration, DocumentPosition)> pauses;
  late ActiveReadingTime time;

  Future<void> emit(WidgetTester tester, ReaderEvent event) async {
    controller._events.add(event);
    await tester.pump();
  }

  Future<void> advance(WidgetTester tester, Duration by) async {
    now += by;
    await tester.pump(by);
  }

  void build({
    Duration idleAfter = const Duration(seconds: 90),
    ReaderStatus status = const ReaderReady(),
    DocumentPosition? resumePosition = _position,
  }) {
    controller = _FakeController(
      status: status,
      resumePosition: resumePosition,
    );
    now = Duration.zero;
    pauses = [];
    time = ActiveReadingTime(
      controller,
      idleAfter: idleAfter,
      onPause: (total, position) => pauses.add((total, position)),
      monotonic: () => now,
    );
  }

  testWidgets('ReaderInteraction de qualquer kind inicia o trecho', (
    tester,
  ) async {
    for (final kind in InteractionKind.values) {
      build();
      await emit(tester, ReaderInteraction(kind: kind));
      expect(time.isRunning, isTrue, reason: '$kind');
      time.dispose();
    }
  });

  testWidgets(
    'PageChanged gesture, accessibility e speech contam; restore e program não',
    (tester) async {
      for (final origin in [
        PageChangeOrigin.gesture,
        PageChangeOrigin.accessibility,
        PageChangeOrigin.speech,
      ]) {
        build();
        await emit(tester, _page(origin));
        expect(time.isRunning, isTrue, reason: '$origin');
        time.dispose();
      }
      for (final origin in [
        PageChangeOrigin.restore,
        PageChangeOrigin.program,
      ]) {
        build();
        await emit(tester, _page(origin));
        expect(time.isRunning, isFalse, reason: '$origin');
        expect(time.total, Duration.zero);
        time.dispose();
      }
    },
  );

  testWidgets('ociosidade fecha o trecho e inclui a janela idleAfter', (
    tester,
  ) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 90));
    expect(time.isRunning, isFalse);
    expect(time.total, const Duration(seconds: 90));
  });

  testWidgets('atividade rearma a ociosidade', (tester) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 60));
    await emit(tester, const ReaderInteraction(kind: InteractionKind.scroll));
    await advance(tester, const Duration(seconds: 89));
    expect(time.isRunning, isTrue);
    await advance(tester, const Duration(seconds: 1));
    expect(time.isRunning, isFalse);
    expect(time.total, const Duration(seconds: 150));
  });

  testWidgets('fala por 10 minutos com a tela parada mantém ativo', (
    tester,
  ) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.speech));
    for (var i = 0; i < 20; i++) {
      await advance(tester, const Duration(seconds: 30));
      expect(time.isRunning, isTrue);
      await emit(tester, const ReaderInteraction(kind: InteractionKind.speech));
    }
    expect(now, const Duration(minutes: 10));
    expect(time.isRunning, isTrue);
    expect(time.total, const Duration(minutes: 10));
    time.dispose();
  });

  for (final state in [
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.detached,
  ]) {
    testWidgets('$state fecha o trecho e grava uma vez', (tester) async {
      build();
      await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
      await advance(tester, const Duration(seconds: 20));
      time.onLifecycleChanged(state);
      expect(time.isRunning, isFalse);
      expect(time.total, const Duration(seconds: 20));
      expect(pauses, [(const Duration(seconds: 20), _position)]);

      time.onLifecycleChanged(state);
      expect(pauses, hasLength(1));
      expect(time.total, const Duration(seconds: 20));
      await advance(tester, const Duration(hours: 1));
      expect(time.total, const Duration(seconds: 20));
    });
  }

  testWidgets('resumed sozinho não retoma; nova atividade retoma', (
    tester,
  ) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 20));
    time.onLifecycleChanged(AppLifecycleState.paused);
    time.onLifecycleChanged(AppLifecycleState.resumed);
    expect(time.isRunning, isFalse);
    await advance(tester, const Duration(seconds: 30));
    expect(time.total, const Duration(seconds: 20));

    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    expect(time.isRunning, isTrue);
    await advance(tester, const Duration(seconds: 10));
    expect(time.total, const Duration(seconds: 30));
    time.dispose();
  });

  testWidgets('paused sem status ReaderReady não chama onPause', (
    tester,
  ) async {
    build(status: const ReaderOpening());
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    time.onLifecycleChanged(AppLifecycleState.paused);
    expect(pauses, isEmpty);
    expect(time.isRunning, isFalse);
  });

  testWidgets('paused sem trecho aberto não chama onPause', (tester) async {
    build();
    time.onLifecycleChanged(AppLifecycleState.paused);
    expect(pauses, isEmpty);
    expect(time.total, Duration.zero);
  });

  testWidgets(
    'fechar o stream de events fecha o trecho sem onPause e sem timer pendente',
    (tester) async {
      build();
      await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
      now = const Duration(seconds: 15);
      await controller.close();
      await tester.pump();
      expect(time.isRunning, isFalse);
      expect(time.total, const Duration(seconds: 15));
      expect(pauses, isEmpty);
      await advance(tester, const Duration(hours: 1));
      expect(time.total, const Duration(seconds: 15));
    },
  );

  testWidgets('dispose cancela assinatura e timer', (tester) async {
    build();
    time.dispose();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    expect(time.isRunning, isFalse);
    expect(time.total, Duration.zero);
  });

  testWidgets('dispose fecha o trecho aberto e cancela o timer', (
    tester,
  ) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 20));
    time.dispose();
    expect(time.isRunning, isFalse);
    expect(time.total, const Duration(seconds: 20));
    await advance(tester, const Duration(hours: 1));
    expect(time.total, const Duration(seconds: 20));
  });

  testWidgets('eventos que não são atividade não iniciam o trecho', (
    tester,
  ) async {
    build();
    await emit(
      tester,
      const PositionSettled(
        origin: PageChangeOrigin.program,
        position: _position,
        progress: 0.5,
      ),
    );
    await emit(
      tester,
      const PositionSettled(
        origin: PageChangeOrigin.gesture,
        position: _position,
        progress: 0.5,
      ),
    );
    await emit(tester, InternalLinkTapped(target: _position, fromNote: false));
    expect(time.isRunning, isFalse);
    expect(time.total, Duration.zero);
  });

  testWidgets('paused com resumePosition nulo não chama onPause', (
    tester,
  ) async {
    build(resumePosition: null);
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    time.onLifecycleChanged(AppLifecycleState.paused);
    expect(pauses, isEmpty);
    expect(time.isRunning, isFalse);
  });

  testWidgets('total inclui o trecho em andamento', (tester) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    now = const Duration(seconds: 20);
    expect(time.total, const Duration(seconds: 20));
    time.dispose();
  });

  testWidgets('total segue legível após fechar por ociosidade', (tester) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 90));
    expect(time.isRunning, isFalse);
    time.onLifecycleChanged(AppLifecycleState.paused);
    expect(pauses, isEmpty);
    expect(time.total, const Duration(seconds: 90));
    time.dispose();
  });

  testWidgets('total lido antes de dispose reflete o trecho aberto', (
    tester,
  ) async {
    build();
    await emit(tester, const ReaderInteraction(kind: InteractionKind.tap));
    await advance(tester, const Duration(seconds: 30));
    final before = time.total;
    time.dispose();
    expect(before, const Duration(seconds: 30));
    expect(time.total, before);
  });
}
