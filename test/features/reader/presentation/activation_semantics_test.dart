// O leitor de tela ativa a imagem que é alvo (0.3.0): a ação de toque do nó
// dela, na hora, nas páginas e na rolagem; desligado, nada muda.
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';

import '../../../support/activation_rig.dart';

Widget Function(ActivationRig) _reader(Set<ActivationTarget> targets) =>
    (r) => GalleyReader(controller: r.c, doubleTapTargets: targets);

/// Os nós de imagem na tela.
List<SemanticsData> _images(WidgetTester tester) {
  final out = <SemanticsNode>[];
  void visit(SemanticsNode n) {
    if (n.getSemanticsData().flagsCollection.isImage) out.add(n);
    n.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(tester.getSemantics(find.byType(GalleyReader)));
  return [for (final n in out) n.getSemanticsData()];
}

bool _taps(SemanticsData d) => d.hasAction(SemanticsAction.tap);

void main() {
  const body =
      '<div><img src="m.png" alt="Mapa"/></div>'
      '<div><img src="n.png"/></div>'
      '<div><img src="i.png" alt="Ícone"/></div>'
      '<div><a href="http://x"><img src="l.png" alt="Figura"/></a></div>'
      '<p>Fim.</p>';

  for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
    testWidgets('${mode.name}: só o alvo com alt ganha a ação', (t) async {
      final handle = t.ensureSemantics();
      final r = await ActivationRig.open(
        t,
        body: (_) => body,
        reader: _reader(const {}),
        layout: GalleyLayout(mode: mode),
        extra: {
          'OEBPS/m.png': pngOf(200, 100),
          'OEBPS/n.png': pngOf(200, 100),
          'OEBPS/i.png': pngOf(20, 20),
          'OEBPS/l.png': pngOf(200, 100),
        },
      );
      // Desligado: as imagens com alt, sem ação.
      expect(_images(t).map((d) => (d.label, _taps(d))), [
        ('Mapa', false),
        ('Ícone', false),
        ('Figura', false),
      ]);

      await r.pumpReader(_reader(const {ActivationTarget.image}));
      await t.pump();
      expect(_images(t).map((d) => (d.label, _taps(d))), [
        ('Mapa', true),
        ('Ícone', false),
        ('Figura', false),
      ]);
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));

      r.h.events.clear();
      t.semantics.tap(find.semantics.byLabel('Mapa'));
      await t.pump();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.accessibility),
        isA<ImageActivated>()
            .having((e) => e.image.alt, 'alt', 'Mapa')
            .having((e) => e.anchorRect, 'anchorRect', r.imageRect()),
      ]);

      // Desligado de novo, a ação some.
      await r.pumpReader(_reader(const {}));
      await t.pump();
      expect(_images(t).any(_taps), isFalse);
      await r.close();
      handle.dispose();
    });
  }
}
