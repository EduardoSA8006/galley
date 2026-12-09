import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley_example/app/app.dart';
import 'package:galley_example/features/reader/data/book_repository.dart';
import 'package:galley_example/features/reader/presentation/reader_providers.dart';
import 'package:material_ui/material_ui.dart';

/// Capa "raster" cujos bytes não decodificam.
EpubCoverImage _brokenCover() => EpubCoverImage(
  bytes: Uint8List.fromList([1, 2, 3]),
  mediaType: 'image/png',
  declaredMediaType: 'image/png',
  isRaster: true,
  cover: const EpubCover(
    path: 'cover.png',
    mediaType: 'image/png',
    source: EpubCoverSource.guide,
    confidence: EpubCoverConfidence.declared,
  ),
);

/// Repositório falso: devolve um [EpubInfo] montado no teste, sem capa.
class _FakeRepository implements BookRepository {
  _FakeRepository(this.info);

  final EpubInfo info;

  @override
  Future<EpubInfo> readSampleInfo() async => info;

  @override
  Future<EpubBook> openSample() => throw UnimplementedError();
}

EpubInfo _info({EpubCoverImage? cover, bool drm = true}) => EpubInfo(
  metadata: EpubMetadata(
    titles: [EpubTitle(text: 'A Torre')],
    creators: [EpubContributor(name: 'Ana Autora')],
    rawLanguages: const ['pt-BR'],
    publishers: const ['Editora X'],
    subjects: const [
      EpubSubject(label: 'Fantasia'),
      EpubSubject(label: 'Aventura'),
    ],
    description: '<p>Uma sinopse longa.</p>',
    rawSeries: const [
      EpubRawSeries(
        source: EpubSeriesSource.calibre,
        name: 'Série',
        rawPosition: '2',
      ),
    ],
  ),
  version: EpubVersion.epub3,
  rendition: const EpubRendition(),
  direction: PageProgressionDirection.ltr,
  coverImage: cover,
  drmProtected: drm,
);

Future<void> _pumpApp(WidgetTester tester, {EpubInfo? info}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bookRepositoryProvider.overrideWithValue(
          _FakeRepository(info ?? _info()),
        ),
      ],
      child: const GalleyExampleApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a biblioteca mostra título, autor e o cadeado do DRM', (
    tester,
  ) async {
    await _pumpApp(tester);

    expect(find.text('A Torre'), findsOneWidget);
    expect(find.text('Ana Autora'), findsOneWidget);
    expect(find.byKey(const Key('library-drm')), findsOneWidget);
    expect(find.byIcon(Icons.menu_book), findsOneWidget);
  });

  testWidgets('os detalhes mostram série, assuntos, sinopse e capa genérica', (
    tester,
  ) async {
    await _pumpApp(tester);
    await tester.tap(find.byKey(const Key('library-book')));
    await tester.pumpAndSettle();

    expect(find.text('Série #2'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Fantasia'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Aventura'), findsOneWidget);
    expect(find.text('Uma sinopse longa.'), findsOneWidget);
    expect(find.text('Editora X · pt-BR'), findsOneWidget);
    expect(find.byKey(const Key('cover-placeholder')), findsOneWidget);
    expect(find.byKey(const Key('book-read')), findsOneWidget);
  });

  testWidgets('capa ilegível vira o ícone de livro, na biblioteca e nos '
      'detalhes', (tester) async {
    await _pumpApp(tester, info: _info(cover: _brokenCover()));
    expect(find.byKey(const Key('cover-error')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library-book')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cover-error')), findsOneWidget);
  });

  testWidgets('com DRM o botão Ler fica desabilitado', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byKey(const Key('library-book')));
    await tester.pumpAndSettle();

    final read = tester.widget<FilledButton>(
      find.byKey(const Key('book-read')),
    );
    expect(read.onPressed, isNull);
  });

  testWidgets('sem DRM o botão Ler fica habilitado', (tester) async {
    await _pumpApp(tester, info: _info(drm: false));
    await tester.tap(find.byKey(const Key('library-book')));
    await tester.pumpAndSettle();

    final read = tester.widget<FilledButton>(
      find.byKey(const Key('book-read')),
    );
    expect(read.onPressed, isNotNull);
  });
}
