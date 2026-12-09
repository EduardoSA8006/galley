import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.path});

  final String path;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  // #docregion open
  final _controller = GalleyController();
  EpubBook? _book;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final book = await EpubBook.open(widget.path);
    if (!mounted) {
      await book.close();
      return;
    }
    _book = book;
    await _controller.open(book);
  }
  // #enddocregion open

  // #docregion show
  @override
  Widget build(BuildContext context) {
    return GalleyReader(controller: _controller);
  }
  // #enddocregion show

  // #docregion close
  @override
  void dispose() {
    _controller.dispose();
    final book = _book;
    if (book != null) unawaited(book.close());
    super.dispose();
  }
  // #enddocregion close
}
