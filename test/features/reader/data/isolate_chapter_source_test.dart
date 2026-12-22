// O teste confere os contadores do casamento no isolate raiz.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/reader/data/isolate_chapter_source.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';
import '../../../support/worker_faults.dart';
import 'chapter_source_contract.dart';

Future<IsolateChapterSource> _spawn(EpubBook book) =>
    IsolateChapterSource.spawn(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );

void main() {
  // No `group`: o `setUp`/`tearDown` do contrato não vale para os outros
  // testes do arquivo.
  group('contrato', () {
    chapterSourceContract(
      (book, {required preferences, required environment}) =>
          IsolateChapterSource.spawn(
            book,
            preferences: preferences,
            environment: environment,
            // Sem espera entre recriações: o contrato provoca 5 quedas sem
            // culpado; as esperas reais são do teste do vigia.
            respawnWaits: kNoRespawnWaits,
          ),
      (source, duringRequest) => (source as IsolateChapterSource).crashForTest(
        duringRequest: duringRequest,
      ),
    );
  });

  group('só isolate', () {
    test('XML e cascata não rodam no isolate raiz', () async {
      final book = await contractBook();
      final source = await _spawn(book);
      lastFullMatchAttempts = -1;
      styleAttributeParses = -1;
      final input = await source.chapter(1);
      expect(input.boxes, isNotNull);
      expect(lastFullMatchAttempts, -1);
      expect(styleAttributeParses, -1);
      await source.dispose();
      await book.close();
    });

    test('dispose encerra o isolate (onExit)', () async {
      final book = await readerBook();
      final source = await _spawn(book);
      await source.chapter(0);
      await source.dispose();
      await source.debugWorkerExited;
      await book.close();
    });

    test('caixas de tabela, float e imagem chegam intactas', () async {
      final book = await readerBook(
        css: 'img{float:right;width:10px} td{border:1px solid red}',
        extra: {
          'OEBPS/img.png': contractPng,
          readerChapterPath(0): readerChapter(
            '<table><caption>c</caption><tr><td>a</td><td>b</td></tr>'
            '<tr><td colspan="2">c</td></tr></table>'
            '<p><img src="img.png" alt="x"/>texto <b>forte</b><br/>fim</p>'
            '<ruby>漢<rt>kan</rt></ruby>',
          ),
        },
      );
      final source = await _spawn(book);
      final input = await source.chapter(0);
      final direct = await directChapter(book, 0);
      expect(dumpBoxes(input.boxes!), dumpBoxes(direct.boxes));
      await source.dispose();
      await book.close();
    });

    test('bytes do livro em pedaços de 4 MiB, um por evento', () async {
      final random = Random(7);
      final big = Uint8List.fromList([
        for (var i = 0; i < 9 * 1024 * 1024; i++) random.nextInt(256),
      ]);
      final book = await readerBook(extra: {'OEBPS/big.png': big});
      final source = await _spawn(book);
      expect(source.debugChunksSent, 3);
      expect(await source.resource('OEBPS/big.png'), big);
      await source.dispose();
      await book.close();
    });

    test('livro aberto de arquivo: só o caminho vai ao worker', () async {
      final dir = await Directory.systemTemp.createTemp('galley_worker');
      try {
        final file = File('${dir.path}/livro.epub');
        await file.writeAsBytes(
          buildEpub({
            'OEBPS/content.opf': opf3(
              manifest:
                  '<item id="a" href="a.xhtml" '
                  'media-type="application/xhtml+xml"/>',
              spine: '<itemref idref="a"/>',
            ),
            'OEBPS/a.xhtml': readerChapter('<p>a</p>'),
          }),
        );
        final book = await EpubBook.open(file.path);
        final source = await _spawn(book);
        expect(source.debugChunksSent, 0);
        expect((await source.chapter(0)).document.path, 'OEBPS/a.xhtml');
        await source.dispose();
        await book.close();
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test(
      'arquivo apagado antes do worker: o motivo atravessa o isolate',
      () async {
        final dir = await Directory.systemTemp.createTemp('galley_worker');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/livro.epub');
        await file.writeAsBytes(await (await contractBook()).readAllBytes());
        final book = await EpubBook.open(file.path);
        addTearDown(book.close);
        await file.rename('${dir.path}/outro.epub');
        await expectLater(
          _spawn(book),
          throwsA(
            isA<BookFileUnavailableException>()
                .having((e) => e.path, 'path', file.path)
                .having((e) => e.cause, 'cause', isA<PathNotFoundException>()),
          ),
        );
      },
      skip: Platform.isWindows
          ? 'O Windows não renomeia arquivo aberto.'
          : null,
    );

    test(
      'laço síncrono no worker: kill derruba, pedido seguinte atendido',
      () async {
        final book = await contractBook();
        addTearDown(book.close);
        // Prazos de 2 s: o laço é infinito, e a folga evita um 2º estouro
        // (que envenenaria o capítulo) no pedido repetido num CI lento.
        final src = await IsolateChapterSource.spawn(
          book,
          preferences: ReaderPreferences.none,
          environment: kLayoutTestEnvironment,
          deadlines: const WatchdogDeadlines(
            base: Duration(seconds: 2),
            perMiB: Duration.zero,
            cap: Duration(seconds: 2),
            noChapter: Duration(seconds: 2),
          ),
          debugBuild: false,
        );
        addTearDown(src.dispose);
        final codes = <String>[];
        final sub = src.diagnostics.listen((d) => codes.add(d.code));
        addTearDown(sub.cancel);
        // Aquece o código do pipeline no grupo de isolates: o pedido repetido
        // no worker novo cabe com folga no prazo.
        await src.chapter(0);
        final exited = src.debugWorkerExited;
        src.hangForTest();
        // O erro, se houver, vira valor: nunca fica sem dono.
        final f = src
            .chapter(1)
            .then<Object>((v) => v, onError: (Object e, StackTrace _) => e);
        // Só o `kill` do vigia tira o worker do `while (true) {}`.
        await exited.timeout(const Duration(seconds: 30));
        expect(
          await f.timeout(const Duration(seconds: 60)),
          isA<ChapterInput>(),
        ); // repetido no worker novo (A2)
        expect(codes, contains(DiagnosticCodes.readerWorkerTimedOut));
        expect(codes, contains(DiagnosticCodes.readerWorkerRestarted));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('timings: o tempo de cálculo do worker vem com o capítulo', () async {
      final book = await readerBook();
      final source = await _spawn(book);
      final timings = <ChapterTiming>[];
      final sub = source.timings.listen(timings.add);
      final input = await source.chapter(0);
      expect(timings, hasLength(1));
      expect(timings.single.styleEpoch, input.styleEpoch);
      expect(timings.single.workerMicros, greaterThan(0));
      expect(
        timings.single.replyMicros,
        greaterThanOrEqualTo(timings.single.workerMicros),
      );
      await sub.cancel();
      await source.dispose();
      await book.close();
    });
  });
}
