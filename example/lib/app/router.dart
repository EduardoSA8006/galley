import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/book_details/presentation/book_details_page.dart';
import '../features/library/presentation/library_page.dart';
import '../features/reader/presentation/reader_page.dart';

/// Caminho da biblioteca.
const String libraryPath = '/';

/// Caminho da página de detalhes do livro.
const String bookPath = '/book';

/// Caminho do leitor.
const String readerPath = '/reader';

/// Roteador do app: `/` (biblioteca), `/book` (detalhes) e `/reader` (leitor).
final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: libraryPath, builder: (_, _) => const LibraryPage()),
      GoRoute(path: bookPath, builder: (_, _) => const BookDetailsPage()),
      GoRoute(path: readerPath, builder: (_, _) => const ReaderPage()),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
