import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/library/presentation/library_page.dart';
import '../features/reader/presentation/reader_page.dart';

/// Caminho da biblioteca.
const String libraryPath = '/';

/// Caminho do leitor.
const String readerPath = '/reader';

/// Roteador do app: `/` (biblioteca) e `/reader` (leitor).
final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: libraryPath, builder: (_, _) => const LibraryPage()),
      GoRoute(path: readerPath, builder: (_, _) => const ReaderPage()),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
