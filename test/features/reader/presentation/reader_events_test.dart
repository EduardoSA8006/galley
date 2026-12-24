import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

DocumentPosition _pos(int spine, [int offset = 0]) =>
    DocumentPosition(spine, 0, offset, href: 'c$spine.xhtml');

ReaderNote _note({String id = '0:a', Rect? rect}) => ReaderNote(
  id: id,
  referenceStart: _pos(0, 1),
  referenceEnd: _pos(0, 2),
  target: _pos(1),
  anchorRect: rect ?? const Rect.fromLTWH(1, 2, 3, 4),
  detection: NoteDetection.semantic,
);

String _describe(ReaderEvent e) => switch (e) {
  PageChanged() => 'page',
  ReaderInteraction() => 'interaction',
  HighlightTapped() => 'highlight',
  NoteTapped() => 'note',
  InternalLinkTapped() => 'internal',
  ExternalLinkTapped() => 'external',
  PositionSettled() => 'settled',
  BookEndReached() => 'end',
  ImageActivated() => 'image',
  TableActivated() => 'table',
  LinkLongPressed() => 'held',
};

ReaderImage _image({
  String href = 'm.png',
  int node = 3,
  Size size = const Size(20, 10),
  String? book = 'aa',
}) => ReaderImage(
  href: href,
  position: DocumentPosition(0, node, 0, href: 'c0.xhtml'),
  naturalSize: size,
  load: () async => Uint8List(0),
  bookFingerprint: book,
);

void _equalPair(Object a, Object b, Object different) {
  expect(a, b);
  expect(a.hashCode, b.hashCode);
  expect(a, isNot(different));
  expect(a.toString(), isNotEmpty);
}

void main() {
  test('InteractionKind: select, speech e key no fim, nessa ordem', () {
    expect(InteractionKind.values, [
      InteractionKind.tap,
      InteractionKind.drag,
      InteractionKind.scroll,
      InteractionKind.accessibility,
      InteractionKind.select,
      InteractionKind.speech,
      InteractionKind.key,
    ]);
  });

  test('ReaderImage: igual pelo lugar e pelo livro, com outro load', () {
    _equalPair(_image(), _image(size: const Size(1, 1)), _image(node: 4));
    expect(_image(), isNot(_image(href: 'n.png')));
    expect(_image(), isNot(_image(book: 'bb')));
    const rect = Rect.fromLTWH(0, 0, 10, 10);
    _equalPair(
      ImageActivated(image: _image(), anchorRect: rect),
      ImageActivated(image: _image(), anchorRect: rect),
      ImageActivated(image: _image(), anchorRect: Rect.zero),
    );
    expect(
      _describe(ImageActivated(image: _image(), anchorRect: rect)),
      'image',
    );
  });

  test('igualdade por valor de estilo e marcação', () {
    _equalPair(
      const HighlightStyle.background(0xFFFFFF00),
      const HighlightStyle.background(0xFFFFFF00),
      const HighlightStyle.underline(0xFFFFFF00),
    );
    const bg = HighlightStyle.background(0x80FF0000);
    expect(bg.isBackground, isTrue);
    expect(bg.color, 0x80FF0000);
    expect(const HighlightStyle.underline(1).isBackground, isFalse);
    _equalPair(
      Highlight(id: 'h', start: _pos(0), end: _pos(0, 5), style: bg),
      Highlight(id: 'h', start: _pos(0), end: _pos(0, 5), style: bg),
      Highlight(id: 'x', start: _pos(0), end: _pos(0, 5), style: bg),
    );
  });

  test('igualdade por valor de seleção e nota', () {
    ReaderSelection sel({bool adj = false}) => ReaderSelection(
      start: _pos(0),
      end: _pos(0, 3),
      text: 'abc',
      anchorRect: const Rect.fromLTWH(0, 0, 1, 1),
      isAdjusting: adj,
    );
    _equalPair(sel(), sel(), sel(adj: true));
    _equalPair(_note(), _note(), _note(id: '0:b'));
    expect(_note().id, '0:a');
  });

  test('igualdade por valor dos eventos', () {
    PageChanged page(int n) => PageChanged(
      origin: PageChangeOrigin.gesture,
      page: n,
      position: _pos(0),
    );
    _equalPair(page(2), page(2), page(3));
    _equalPair(
      const ReaderInteraction(kind: InteractionKind.select),
      const ReaderInteraction(kind: InteractionKind.select),
      const ReaderInteraction(kind: InteractionKind.tap),
    );
    _equalPair(
      HighlightTapped(ids: const ['a', 'b'], anchorRect: Rect.zero),
      HighlightTapped(ids: const ['a', 'b'], anchorRect: Rect.zero),
      HighlightTapped(ids: const ['a'], anchorRect: Rect.zero),
    );
    _equalPair(
      NoteTapped(note: _note()),
      NoteTapped(note: _note()),
      NoteTapped(note: _note(), fromNote: true),
    );
    _equalPair(
      InternalLinkTapped(target: _pos(1)),
      InternalLinkTapped(target: _pos(1)),
      InternalLinkTapped(target: _pos(1), fromNote: true),
    );
    _equalPair(
      ExternalLinkTapped(uri: Uri.parse('https://a.b')),
      ExternalLinkTapped(uri: Uri.parse('https://a.b')),
      ExternalLinkTapped(uri: Uri.parse('https://a.c')),
    );
    expect(NoteTapped(note: _note()).fromNote, isFalse);
  });

  test('fromTable: falso por padrão, e conta na igualdade', () {
    final uri = Uri.parse('https://a.b');
    final note = NoteTapped(note: _note());
    final internal = InternalLinkTapped(target: _pos(1));
    final external = ExternalLinkTapped(uri: uri);
    expect([
      note.fromTable,
      internal.fromTable,
      external.fromTable,
    ], everyElement(isFalse));
    expect(NoteTapped(note: _note(), fromTable: true), isNot(note));
    expect(
      InternalLinkTapped(target: _pos(1), fromTable: true),
      isNot(internal),
    );
    expect(ExternalLinkTapped(uri: uri, fromTable: true), isNot(external));
    expect(
      '${ExternalLinkTapped(uri: uri, fromTable: true)}',
      contains('fromTable: true'),
    );
  });

  test('TableActivated: igual pela tabela e pelo retângulo', () {
    TableActivated event(int node, {double width = 10, double left = 0}) =>
        TableActivated(
          table: ReaderTable(
            position: DocumentPosition(0, node, 0, href: 'c0.xhtml'),
            naturalWidth: width,
            isSqueezed: false,
            bookFingerprint: 'aa',
          ),
          anchorRect: Rect.fromLTWH(left, 0, 1, 1),
        );
    _equalPair(event(3), event(3, width: 20), event(4));
    expect(event(3), isNot(event(3, left: 1)));
  });

  test('ReaderLink e LinkLongPressed: igualdade por valor e toString', () {
    ExternalLink external({int start = 1, int end = 2, String text = 'a'}) =>
        ExternalLink(
          start: _pos(0, start),
          end: _pos(0, end),
          text: text,
          uri: Uri.parse('https://a.b'),
        );
    InternalLink internal({int start = 1, int end = 2, String text = 'a'}) =>
        InternalLink(
          start: _pos(0, start),
          end: _pos(0, end),
          text: text,
          target: _pos(1),
        );
    NoteLink note({int start = 1, int end = 2, String text = 'a'}) => NoteLink(
      start: _pos(0, start),
      end: _pos(0, end),
      text: text,
      note: _note(),
    );
    for (final make in [external, internal, note]) {
      _equalPair(make(), make(), make(start: 0));
      expect(make(), isNot(make(end: 3)));
      expect(make(), isNot(make(text: 'b')));
    }
    expect(
      external(),
      isNot(
        ExternalLink(
          start: _pos(0, 1),
          end: _pos(0, 2),
          text: 'a',
          uri: Uri.parse('https://a.c'),
        ),
      ),
    );
    expect(
      internal(),
      isNot(
        InternalLink(
          start: _pos(0, 1),
          end: _pos(0, 2),
          text: 'a',
          target: _pos(2),
        ),
      ),
    );
    expect(
      note(),
      isNot(
        NoteLink(
          start: _pos(0, 1),
          end: _pos(0, 2),
          text: 'a',
          note: _note(id: '0:b'),
        ),
      ),
    );
    expect(
      external().toString(),
      'ExternalLink(${_pos(0, 1)}..${_pos(0, 2)}, "a", https://a.b)',
    );
    expect(
      internal().toString(),
      'InternalLink(${_pos(0, 1)}..${_pos(0, 2)}, "a", ${_pos(1)})',
    );
    expect(
      note().toString(),
      'NoteLink(${_pos(0, 1)}..${_pos(0, 2)}, "a", ${_note()})',
    );

    const rect = Rect.fromLTWH(0, 0, 10, 10);
    LinkLongPressed held({
      ReaderLink? link,
      Rect anchorRect = rect,
      bool fromNote = false,
      bool fromTable = false,
    }) => LinkLongPressed(
      link: link ?? external(),
      anchorRect: anchorRect,
      fromNote: fromNote,
      fromTable: fromTable,
    );
    _equalPair(held(), held(), held(link: internal()));
    expect(held(), isNot(held(anchorRect: Rect.zero)));
    expect(held(), isNot(held(fromNote: true)));
    expect(held(), isNot(held(fromTable: true)));
    expect(_describe(held()), 'held');
    expect(
      held().toString(),
      'LinkLongPressed(${external()}, $rect, fromNote: false, '
      'fromTable: false)',
    );
  });

  test('PositionSettled: igualdade por valor e toString', () {
    PositionSettled settled(int offset, {double progress = 0.25}) =>
        PositionSettled(
          origin: PageChangeOrigin.gesture,
          position: _pos(1, offset),
          progress: progress,
        );
    _equalPair(settled(3), settled(3), settled(4));
    expect(settled(3), isNot(settled(3, progress: 0.5)));
    expect(
      settled(3),
      isNot(
        PositionSettled(
          origin: PageChangeOrigin.program,
          position: _pos(1, 3),
          progress: 0.25,
        ),
      ),
    );
    expect(
      settled(3).toString(),
      'PositionSettled(gesture, ${_pos(1, 3)}, 0.25)',
    );
  });

  test('HighlightTapped.ids é uma cópia não modificável', () {
    final original = ['a', 'b'];
    final event = HighlightTapped(ids: original, anchorRect: Rect.zero);
    final hash = event.hashCode;
    original.add('c');
    expect(event.ids, ['a', 'b']);
    expect(event.hashCode, hash);
    expect(() => event.ids.add('x'), throwsUnsupportedError);
  });

  test('switch exaustivo sobre ReaderEvent com os 7 casos', () {
    final events = <ReaderEvent>[
      PageChanged(origin: PageChangeOrigin.program, page: 1, position: _pos(0)),
      const ReaderInteraction(kind: InteractionKind.tap),
      HighlightTapped(ids: const ['a'], anchorRect: Rect.zero),
      NoteTapped(note: _note()),
      InternalLinkTapped(target: _pos(1)),
      ExternalLinkTapped(uri: Uri.parse('https://a.b')),
      PositionSettled(
        origin: PageChangeOrigin.program,
        position: _pos(0),
        progress: 0,
      ),
    ];
    expect(events.map(_describe).toSet(), hasLength(7));
  });
}
