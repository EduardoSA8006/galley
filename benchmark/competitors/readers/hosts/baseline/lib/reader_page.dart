import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'bench_shell.dart';

/// Leitor do host baseline: não lê EPUB. Serve de piso (`blank`) e de
/// calibração de latência (`delay`) para as medições.
class BaselineReaderPage extends StatefulWidget {
  const BaselineReaderPage({
    super.key,
    required this.launch,
    required this.background,
  });

  final BenchLaunch launch;
  final Color background;

  @override
  State<BaselineReaderPage> createState() => _BaselineReaderPageState();
}

class _BaselineReaderPageState extends State<BaselineReaderPage> {
  static const _espera = Duration(milliseconds: 500);

  Timer? _timer;
  final Stopwatch _relogio = Stopwatch();
  bool _mostra = false;

  @override
  void initState() {
    super.initState();
    if (widget.launch.mode == BenchMode.delay) {
      _relogio.start();
      // Timer simples, sem reagendar; o Stopwatch só registra o tempo real.
      _timer = Timer(_espera, () {
        debugPrint(
          'baseline: delay disparou aos ${_relogio.elapsedMilliseconds} ms',
        );
        if (mounted) setState(() => _mostra = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: widget.background,
    child: Center(
      child: _mostra
          ? const Text(
              'Calibração 500 ms',
              style: TextStyle(color: Color(0xFF000000), fontSize: 24),
            )
          : null,
    ),
  );
}
