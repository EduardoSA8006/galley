import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';

/// Aplicativo de exemplo do Galley: biblioteca com o EPUB embutido e um
/// leitor completo feito só com a API pública do pacote.
class GalleyExampleApp extends ConsumerWidget {
  /// Cria o aplicativo.
  const GalleyExampleApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: 'Galley Example',
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    routerConfig: ref.watch(routerProvider),
  );
}
