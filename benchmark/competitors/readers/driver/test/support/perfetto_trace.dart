// Escritor mínimo de traces Perfetto (protobuf binário) para os testes que
// rodam o `trace_processor_shell` de verdade sobre as consultas de
// `perfetto/*.sql`. Só os campos usados aqui; números de campo conferidos nos
// `.proto` da v59.1 (trace_packet, frameworks_native_trace_packet,
// ftrace_event, sched, power, print, process_tree, clock_snapshot).

import 'dart:convert';
import 'dart:typed_data';

/// Mensagem protobuf em construção.
final class Pb {
  final BytesBuilder _b = BytesBuilder();

  void _varint(int v) {
    // Inteiros negativos viram 10 bytes (complemento de 2 em 64 bits).
    var x = v;
    for (var i = 0; i < 10; i++) {
      final byte = x & 0x7f;
      x = x >>> 7;
      if (x == 0) {
        _b.addByte(byte);
        return;
      }
      _b.addByte(byte | 0x80);
    }
  }

  Pb int64(int field, int v) {
    _varint(field << 3);
    _varint(v);
    return this;
  }

  Pb boolean(int field, bool v) => int64(field, v ? 1 : 0);

  Pb bytes(int field, List<int> v) {
    _varint((field << 3) | 2);
    _varint(v.length);
    _b.add(v);
    return this;
  }

  Pb string(int field, String v) => bytes(field, utf8.encode(v));

  Pb message(int field, Pb m) => bytes(field, m.toBytes());

  Uint8List toBytes() => _b.toBytes();
}

/// Trace com pacotes em ordem; `trusted_packet_sequence_id` fixo.
final class TraceBuilder {
  final Pb _trace = Pb();

  void _packet(int ts, void Function(Pb p) body) {
    final p = Pb()
      ..int64(8, ts)
      ..int64(10, 1);
    body(p);
    _trace.message(1, p);
  }

  /// `ProcessTree` com um processo e as threads dele.
  void process(
    int ts,
    int pid,
    String name, {
    List<(int, String)> threads = const [],
  }) {
    _packet(ts, (p) {
      final tree = Pb()
        ..message(
          1,
          Pb()
            ..int64(1, pid)
            ..int64(2, 1)
            ..string(3, name),
        );
      for (final (tid, tname) in threads) {
        tree.message(
          2,
          Pb()
            ..int64(1, tid)
            ..string(2, tname)
            ..int64(3, pid),
        );
      }
      p.message(2, tree);
    });
  }

  /// `ClockSnapshot` com REALTIME (1) e BOOTTIME (6, o relógio do trace).
  void clockSnapshot(int bootNs, int realtimeNs) {
    _packet(bootNs, (p) {
      p.message(
        6,
        Pb()
          ..message(
            1,
            Pb()
              ..int64(1, 6)
              ..int64(2, bootNs),
          )
          ..message(
            1,
            Pb()
              ..int64(1, 1)
              ..int64(2, realtimeNs),
          ),
      );
    });
  }

  int _cookie = 0;

  /// Um quadro de superfície do FrameTimeline: começa em [startNs] e é
  /// apresentado em [presentNs] (`FrameEnd`).
  void surfaceFrame({
    required int pid,
    required String layer,
    required int startNs,
    required int presentNs,
    int presentType = 1, // PRESENT_ON_TIME; 4 = PRESENT_DROPPED
    int jankType = 1, // JANK_NONE
  }) {
    final cookie = ++_cookie;
    _packet(startNs, (p) {
      p.message(
        76,
        Pb()..message(
          4,
          Pb()
            ..int64(1, cookie)
            ..int64(2, 1000 + cookie)
            ..int64(3, 5000 + cookie)
            ..int64(4, pid)
            ..string(5, layer)
            ..int64(6, presentType)
            ..boolean(7, true)
            ..boolean(8, false)
            ..int64(9, jankType)
            ..int64(10, 1)
            ..boolean(11, true),
        ),
      );
    });
    _packet(presentNs, (p) {
      p.message(76, Pb()..message(5, Pb()..int64(1, cookie)));
    });
  }

  /// Pacote de ftrace com eventos já ordenados por tempo, numa CPU.
  void ftrace(int cpu, List<Pb> events) {
    _packet(0, (p) {
      final bundle = Pb()..int64(1, cpu);
      for (final e in events) {
        bundle.message(2, e);
      }
      p.message(1, bundle);
    });
  }

  Uint8List toBytes() => _trace.toBytes();
}

/// `print` do ftrace (marcador do atrace: `B|pid|nome`, `E|pid`,
/// `C|pid|nome|valor`).
Pb printEvent(int ts, int pid, String buf) => Pb()
  ..int64(1, ts)
  ..int64(2, pid)
  ..message(3, Pb()..string(2, buf));

/// `sched_switch` de [prevPid] para [nextPid].
Pb schedSwitch(int ts, {required int prevPid, required int nextPid}) => Pb()
  ..int64(1, ts)
  ..int64(2, prevPid)
  ..message(
    4,
    Pb()
      ..string(1, prevPid == 0 ? 'swapper/0' : 't$prevPid')
      ..int64(2, prevPid)
      ..int64(3, 120)
      ..int64(4, 0)
      ..string(5, nextPid == 0 ? 'swapper/0' : 't$nextPid')
      ..int64(6, nextPid)
      ..int64(7, 120),
  );

/// `cpu_frequency` (kHz) de [cpu].
Pb cpuFrequency(int ts, {required int cpu, required int khz}) => Pb()
  ..int64(1, ts)
  ..int64(2, 0)
  ..message(
    11,
    Pb()
      ..int64(1, khz)
      ..int64(2, cpu),
  );
