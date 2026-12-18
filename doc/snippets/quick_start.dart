// Quick start shown in README.md, README.pt-BR.md and example/README.md.
// ignore_for_file: public_member_api_docs
// #docregion quick-start
import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

class BookReader extends StatefulWidget {
  const BookReader({super.key, required this.path});
  final String path;

  @override
  State<BookReader> createState() => _BookReaderState();
}

class _BookReaderState extends State<BookReader> {
  final _controller = GalleyController();
  late final Future<EpubBook> _book = EpubBook.open(widget.path)
    ..then((book) {
      if (mounted) _controller.open(book);
    }, onError: (_) {});

  @override
  void dispose() {
    _controller.dispose();
    _book.then((book) => book.close(), onError: (_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _book,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final Object error) => Center(child: Text('$error')),
      AsyncSnapshot(hasData: true) => GalleyReader(controller: _controller),
      _ => const Center(child: Text('Opening…')),
    },
  );
}
// #enddocregion quick-start
