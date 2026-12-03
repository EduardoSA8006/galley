/// O cache do arquivo de notas do `ChapterPipeline` (revisão final da 7a,
/// I1): notas de fim num arquivo próprio não reprocessam o arquivo a cada
/// toque.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show RestyleKind;
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/notes_fixture.dart';

void main() {
  late NotesBook notes;
  late ChapterPipeline pipeline;

  setUp(() async {
    notes = await notesEpub2SeparateFile();
    pipeline = await ChapterPipeline.start(
      notes.book,
      preferences: const ReaderPreferences(),
      environment: kLayoutTestEnvironment,
      sink: const NullDiagnosticSink(),
    );
    // O capítulo da chamada fica na janela de leitura (retido).
    await pipeline.chapter(0, epoch: 1);
  });

  tearDown(() async {
    await pipeline.close();
    await notes.book.close();
  });

  Future<void> tap(int call, {bool note = true}) async {
    final f = await pipeline.noteFragment(
      0,
      call,
      callSuperscript: true,
      epoch: 1,
    );
    expect(f, note ? isNotNull : isNull);
  }

  int call(int i) => notes.named('cap1.xhtml', 'a')[i];

  test('segunda nota do mesmo arquivo não reprocessa o arquivo', () async {
    final before = pipeline.debugMatchCount;
    await tap(call(0)); // notas.xhtml#n1
    expect(pipeline.debugMatchCount, before + 1);
    await tap(call(1)); // notas.xhtml#n2
    await tap(call(0));
    expect(pipeline.debugMatchCount, before + 1);
    // Não entra na janela de leitura.
    expect(pipeline.retainedSpines, [0]);
  });

  test('guarda só o último arquivo de notas', () async {
    final before = pipeline.debugMatchCount;
    await tap(call(0)); // notas.xhtml
    // notas-soltas.xhtml (o primeiro bloco do arquivo não é nota, mas o
    // arquivo é lido e casado).
    await tap(call(2), note: false);
    expect(pipeline.debugMatchCount, before + 2);
    await tap(call(0)); // notas.xhtml de novo: saiu do cache
    expect(pipeline.debugMatchCount, before + 3);
  });

  test('restyle de métricas invalida o arquivo de notas guardado', () async {
    await tap(call(0));
    final before = pipeline.debugMatchCount;
    final kind = await pipeline.restyle(
      const ReaderPreferences(fontSize: Preference(1.5)),
      kLayoutTestEnvironment,
    );
    expect(kind, RestyleKind.metrics);
    await tap(call(1));
    expect(pipeline.debugMatchCount, before + 1);
  });

  test('restyle só de cores mantém o casamento guardado', () async {
    await tap(call(0));
    final before = pipeline.debugMatchCount;
    await pipeline.restyle(
      const ReaderPreferences(),
      const StyleEnvironment(pageWidth: 448, pageHeight: 624),
    );
    await tap(call(1));
    expect(pipeline.debugMatchCount, before);
  });

  test('close solta o arquivo de notas guardado', () async {
    await tap(call(0));
    expect(pipeline.debugNoteTargetSpine, 1);
    await pipeline.close();
    expect(pipeline.debugNoteTargetSpine, isNull);
  });
}
