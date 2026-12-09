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
  late final Future<EpubBook> _book;
  GalleyException? _error;

  @override
  void initState() {
    super.initState();
    _book = EpubBook.open(widget.path);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _controller.open(await _book);
    } on GalleyException catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }
  // #enddocregion open

  // #docregion show
  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) return Center(child: Text('$error'));
    return GalleyReader(controller: _controller);
  }
  // #enddocregion show

  // #docregion close
  @override
  void dispose() {
    _controller.dispose();
    unawaited(_book.then((book) => book.close(), onError: (_) {}));
    super.dispose();
  }
  // #enddocregion close
}
