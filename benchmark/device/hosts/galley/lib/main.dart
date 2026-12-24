import 'package:flutter/services.dart';

import 'host_app.dart';
import 'run_flow.dart';

Future<void> main() => runHost(_AndroidPlatform());

/// Fala com a `MainActivity`.
final class _AndroidPlatform implements HostPlatform {
  static const _channel = MethodChannel('galleybench/launch');

  @override
  Future<Launch> launch() async =>
      _read((await _channel.invokeMapMethod<String, Object?>('launch'))!);

  @override
  void listen({
    required void Function(Launch) onLaunch,
    required void Function(int? sinceUs) onFocus,
  }) => _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'launch':
        onLaunch(_read((call.arguments as Map).cast()));
      case 'focus':
        onFocus(call.arguments as int?);
    }
  });

  @override
  Future<Map<String, Object?>> deviceState() async =>
      (await _channel.invokeMapMethod<String, Object?>('deviceState'))!;

  Launch _read(Map<String, Object?> m) => (
    extras: {
      for (final key in ['run', 'mode', 'book']) key: m[key],
    },
    filesDir: m['filesDir']! as String,
    processStartUs: (m['startUptimeMs']! as int) * 1000,
    activityUs: m['activityUs']! as int,
    firstActivity: m['firstActivity']! as bool,
  );
}
