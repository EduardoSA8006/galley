// Quick start shown in README.md, README.pt-BR.md and example/README.md.
// ignore_for_file: public_member_api_docs
import 'package:flutter/widgets.dart';
// #docregion quick-start
import 'package:galley/galley.dart';

class BookReader extends StatefulWidget {
  const BookReader({super.key, required this.path});
  final String path;

  @override
  State<BookReader> createState() => _BookReaderState();
}

class _BookReaderState extends State<BookReader> {
  final _controller = GalleyController();
  late final Future<EpubBook> _book = EpubBook.open(widget.path);

  @override
  void initState() {
    super.initState();
    // Opening can throw a GalleyException: see the getting-started guide.
    _book.then(_controller.open);
  }

  @override
  void dispose() {
    _controller.dispose();
    _book.then((book) => book.close(), onError: (_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GalleyReader(controller: _controller);
}
// #enddocregion quick-start
