import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:galley_bench_readers/src/analysis/ink.dart';
import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart'
    show AnalysisGeometry, FrameSummary;
import 'package:galley_bench_readers/src/config/campaign_config.dart'
    show CampaignConfig, Thresholds;
import 'package:galley_bench_readers/src/commands/command_failure.dart';
import 'package:galley_bench_readers/src/commands/doctor_command.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/device/conditions.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/device/thermal_gate.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:galley_bench_readers/src/run/run_analysis.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

const _thermalDump = '''
Thermal Status: 0
Current temperatures from HAL:
	Temperature{mValue=34.5, mType=0, mName=AP, mStatus=0}
	Temperature{mValue=32.3, mType=2, mName=BAT, mStatus=0}
Current cooling devices from HAL:
''';

const _window = '''
        InsetsSource id=ad500001 type=navigationBars frame=[0,2366][1080,2408] visible=true flags=SUPPRESS_SCRIM
        InsetsSource id=2c9b0000 type=statusBars frame=[0,0][1080,70] visible=true flags=
''';

void main() {
  late Directory root;
  late String campaignDir;
  const campaign = 'c1';

  String infoPath() => p.join(campaignDir, 'campaign.json');

  setUp(() {
    root = Directory.systemTemp.createTempSync('doctor_test');
    File(campaignYamlPath()).copySync(p.join(root.path, 'campaign.yaml'));
    campaignDir = p.join(root.path, 'results', campaign);
    CampaignInfo(
      device: {'model': 'SM-A135M'},
      toolchain: {},
      seed: 1,
      thresholds: {},
      sessions: [
        SessionInfo(n: 1, kind: 'wifi', startedAt: DateTime.utc(2026, 12, 4)),
      ],
    ).save(infoPath());
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// Aparelho falso com valores de configuração mutáveis (o `put` grava).
  FakeDevice device({
    String model = 'SM-A135M',
    int battery = 90,
    String lowPower = '0',
    String ramPlus = '0',
    String protect = '0',
  }) {
    final settings = <String, String>{
      'global window_animation_scale': '1.0',
      'global transition_animation_scale': '1.0',
      'global animator_duration_scale': '1.0',
      'system screen_brightness_mode': '1',
      'system screen_brightness': '82',
      'global zen_mode': '0',
      'secure ui_night_mode': '2',
      'global stay_on_while_plugged_in': '0',
      'global airplane_mode_on': '1',
      'global wifi_on': '0',
      'global low_power': lowPower,
      // Chaves pessoais (nomes de app, conta): nunca saem nos versionados.
      'global synced_account_name': 'fulano@example.com',
      'secure autofill_service': 'com.example.senhas/.Autofill',
      'secure accessibility_button_target_component':
          'com.example.clicker/.MouseAccessibilityService',
      'secure notified_non_accessibility_category_services':
          'com.example.kde/.MouseReceiverService',
    };
    final d = FakeDevice();
    d.shellReplies.addAll({
      'getprop ro.product.model': '$model\n',
      'getprop persist.sys.zram.ram_expand_size': '$ramPlus\n',
      'dumpsys battery': ' mProtectBatteryMode: $protect\n',
      'getprop': '[ro.build.version.release]: [14]\n',
      'settings get ': (String c) => '${settings[c.substring(13)] ?? 'null'}\n',
      'settings put ': (String c) {
        final f = c.substring(13).split(' ');
        settings['${f[0]} ${f[1]}'] = f[2].replaceAll("'", '');
        return '';
      },
      'settings delete ': (String c) {
        settings.remove(c.substring(16));
        return '';
      },
      'cmd uimode night no': (String _) {
        settings['secure ui_night_mode'] = '1';
        return '';
      },
      'cmd uimode night yes': (String _) {
        settings['secure ui_night_mode'] = '2';
        return '';
      },
      'cmd notification set_dnd priority': (String _) {
        settings['global zen_mode'] = '1';
        return '';
      },
      'cmd notification set_dnd off': (String _) {
        settings['global zen_mode'] = '0';
        return '';
      },
      'settings list ': (String c) => [
        for (final e in settings.entries)
          if (e.key.startsWith(c.substring(14)))
            '${e.key.split(' ')[1]}='
                '${e.value}',
      ].join('\n'),
      'dumpsys thermalservice': _thermalDump,
      'dumpsys window': _window,
      'wm size': 'Physical size: 1080x2408\n',
    });
    d.shellFallback = '';
    d.batteries.add(
      Battery(levelPct: battery, tempC: 30, plugged: const ['usb']),
    );
    d.thermalReadings.add(
      const ThermalReading(
        cpuC: 34.5,
        battC: 32.3,
        thermalStatus: 0,
        scalingMaxFreqKhz: 1690000,
        cpuinfoMaxFreqKhz: 2002000,
        scalingByPolicy: {'policy0': 2002000, 'policy4': 1690000},
        cpuinfoByPolicy: {'policy0': 2002000, 'policy4': 2002000},
      ),
    );
    d.roiHashes.addAll(['h', 'h']);
    return d;
  }

  CommandRunner<int> runner(FakeDevice d, {String transport = 'usb'}) =>
      CommandRunner<int>('t', 't')..addCommand(
        DoctorCommand(
          root: root,
          device: () => d,
          tools: (_) async => true,
          transport: transport,
          clock: FakeClock(),
        ),
      );

  test('campanha com 1 sessão → abre a sessão 2 em sessions/2/, grava o teto '
      'em repouso e confere a tela fora das barras', () async {
    final d = device();
    final code = await runner(d)
        .run(['doctor', '--campaign', campaign, '--session-kind', 'usb']);
    expect(code, 0);

    final info = CampaignInfo.load(infoPath());
    expect(info.sessions.map((s) => s.n), [1, 2]);
    final s2 = info.sessions.last;
    expect(s2.kind, 'usb');
    expect(restScalingMaxFreqKhz(s2), 1690000);
    expect(s2.conditions['restCpuFreq'], {
      'policy0': {'scalingMaxFreqKhz': 2002000, 'cpuinfoMaxFreqKhz': 2002000},
      'policy4': {'scalingMaxFreqKhz': 1690000, 'cpuinfoMaxFreqKhz': 2002000},
    });
    expect(info.device['cpuThermalSensor'], 'AP');

    final dir = p.join(campaignDir, 'sessions', '2');
    for (final f in [
      'conditions.json',
      'settings-before.json',
      'settings-list-before.json',
      'doctor.json',
    ]) {
      expect(File(p.join(dir, f)).existsSync(), isTrue, reason: f);
    }
    expect(Directory(p.join(campaignDir, 'sessions', '1')).existsSync(), false);
    // Versionados: só a lista de permissão (Task 18, correção 1); o
    // `settings list` inteiro fica em local/, fora do git.
    final listBefore = jsonDecode(
      File(p.join(dir, 'settings-list-before.json')).readAsStringSync(),
    ) as Map;
    expect(listBefore.keys.toSet().difference(committedSettingKeys), isEmpty);
    expect(listBefore['global/window_animation_scale'], '1.0');
    final cond = jsonDecode(
      File(p.join(dir, 'conditions.json')).readAsStringSync(),
    ) as Map;
    for (final ns in ['global', 'system', 'secure']) {
      for (final k in ((cond['settings'] as Map)[ns] as Map).keys) {
        expect(committedSettingKeys, contains('$ns/$k'));
      }
    }
    for (final f in ['settings-list-before.json', 'conditions.json']) {
      final text = File(p.join(dir, f)).readAsStringSync();
      for (final secret in ['example', 'autofill', 'account', 'clicker']) {
        expect(text, isNot(contains(secret)), reason: '$f: $secret');
      }
    }
    expect(
      File(p.join(dir, 'local', 'settings-list-full.json')).readAsStringSync(),
      contains('secure/autofill_service'),
    );
    final before = jsonDecode(
      File(p.join(dir, 'settings-before.json')).readAsStringSync(),
    ) as Map;
    expect(before['global/window_animation_scale'], '1.0');
    expect(before['system/screen_off_timeout'], isNull);
    expect(before.keys, isNot(contains('system/show_touches')));

    // Tela fora das barras: abaixo da de status (70) e acima da de navegação.
    const outside = Rect(0, 70, 1080, 2296);
    expect(d.roiRequests, [outside, outside]);

    final doctor =
        jsonDecode(File(p.join(dir, 'doctor.json')).readAsStringSync()) as Map;
    expect(doctor['warnings'], contains(contains('policy4')));
    expect(doctor['manual'], isNotEmpty);

    // Snapshot gravado antes do primeiro put.
    final firstPut = d.log.indexWhere(
      (c) => c.startsWith('settings put') || c.startsWith('cmd '),
    );
    final snapshotEnd = d.log.indexWhere(
      (c) => c.startsWith('settings get global stay_on_while_plugged_in'),
    );
    expect(snapshotEnd, lessThan(firstPut));
    // Play Protect desligado durante a sessão (Task 18).
    expect(
      d.log,
      contains('settings put global verifier_verify_adb_installs 0'),
    );
  });

  test('sem local/settings-list-full.json: otherSettingsChanged '
      'desconhecido (null), não 0 (Task 18)', () async {
    final d = device();
    await runner(d).run(['doctor', '--campaign', campaign]);
    Directory(p.join(campaignDir, 'sessions', '2', 'local'))
        .deleteSync(recursive: true);
    expect(
      await runner(d).run(['doctor', '--campaign', campaign, '--restore']),
      0,
    );
    final restore = jsonDecode(
      File(p.join(campaignDir, 'sessions', '2', 'restore.json'))
          .readAsStringSync(),
    ) as Map;
    expect(restore.containsKey('otherSettingsChanged'), isTrue);
    expect(restore['otherSettingsChanged'], isNull);
  });

  test('--restore volta cada chave e fecha a sessão', () async {
    final d = device();
    await runner(d).run(['doctor', '--campaign', campaign]);
    d.log.clear();
    expect(
      d.log,
      isNot(contains('settings delete global verifier_verify_adb_installs')),
    );
    final code = await runner(d)
        .run(['doctor', '--campaign', campaign, '--restore']);
    expect(code, 0);
    expect(d.log, contains('settings delete system screen_off_timeout'));
    // Play Protect: aplicado na sessão e devolvido ao original (a chave não
    // existia → `settings delete`).
    expect(
      d.log,
      contains('settings delete global verifier_verify_adb_installs'),
    );
    expect(d.log, contains('cmd uimode night yes'));
    expect(d.log, contains('cmd notification set_dnd off'));
    expect(d.log, contains('settings put global window_animation_scale 1.0'));
    final restore = jsonDecode(
      File(p.join(campaignDir, 'sessions', '2', 'restore.json'))
          .readAsStringSync(),
    ) as Map;
    expect(restore['planKeysNotRestored'], isEmpty);
    expect(restore['settingsListDiff'], isEmpty);
    expect(CampaignInfo.load(infoPath()).sessions.last.endedAt, isNotNull);
  });

  test('sessão anterior sem restauração → recusa abrir outra', () async {
    await runner(device()).run(['doctor', '--campaign', campaign]);
    final d = device();
    await expectLater(
      runner(d).run(['doctor', '--campaign', campaign]),
      throwsA(isA<CommandFailure>()),
    );
    expect(d.log.where((c) => c.startsWith('settings')), isEmpty);
    await runner(d).run(['doctor', '--campaign', campaign, '--restore']);
    expect(await runner(device()).run(['doctor', '--campaign', campaign]), 0);
    expect(CampaignInfo.load(infoPath()).sessions, hasLength(3));
  });

  group('marcador no aparelho', () {
    void newCampaign(String name) => CampaignInfo(
      device: {'model': 'SM-A135M'},
      toolchain: {},
      seed: 1,
      thresholds: {},
    ).save(p.join(root.path, 'results', name, 'campaign.json'));

    int puts(FakeDevice d) => d.log
        .where((c) => c.startsWith('settings put') || c.startsWith('cmd '))
        .length;

    test('gravado com os originais antes do primeiro put', () async {
      final d = device();
      await runner(d).run(['doctor', '--campaign', campaign]);
      final write = d.log.indexWhere(
        (c) => c.contains(deviceMarkerPath) && c.contains('printf'),
      );
      final firstPut = d.log.indexWhere(
        (c) => c.startsWith('settings put') || c.startsWith('cmd '),
      );
      expect(write, greaterThanOrEqualTo(0));
      expect(write, lessThan(firstPut));
      final m = jsonDecode(d.files[deviceMarkerPath]!) as Map;
      expect(m['campaign'], campaign);
      expect(m['session'], 2);
      expect((m['snapshot'] as Map)['global/window_animation_scale'], '1.0');
      expect((m['snapshot'] as Map)['secure/ui_night_mode'], '2');
    });

    test('outra campanha é bloqueada enquanto o marcador existe', () async {
      final d = device();
      await runner(d).run(['doctor', '--campaign', campaign]);
      newCampaign('c2');
      final before = puts(d);
      final getsBefore = d.log
          .where((c) => c.startsWith('settings get'))
          .length;
      await expectLater(
        runner(d).run(['doctor', '--campaign', 'c2']),
        throwsA(
          isA<CommandFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains('campanha $campaign'), contains('--restore')),
          ),
        ),
      );
      expect(puts(d), before);
      expect(
        d.log.where((c) => c.startsWith('settings get')).length,
        getsBefore,
      );
      expect(
        Directory(p.join(root.path, 'results', 'c2', 'sessions')).existsSync(),
        isFalse,
      );
      expect(d.files, contains(deviceMarkerPath));
    });

    test(
      'apagar results/ não perde os originais: restore pelo marcador',
      () async {
        final d = device();
        await runner(d).run(['doctor', '--campaign', campaign]);
        Directory(campaignDir).deleteSync(recursive: true);
        d.log.clear();
        final code = await runner(d)
            .run(['doctor', '--campaign', campaign, '--restore']);
        expect(code, 0);
        expect(
          d.log,
          contains('settings put global window_animation_scale 1.0'),
        );
        expect(d.log, contains('settings delete system screen_off_timeout'));
        expect(d.log, contains('cmd uimode night yes'));
        expect(d.log, contains('cmd notification set_dnd off'));
        expect(d.files, isNot(contains(deviceMarkerPath)));
        // Depois disso, uma campanha nova abre normalmente.
        newCampaign('c3');
        final fresh = device();
        d.batteries.addAll(fresh.batteries);
        d.thermalReadings.addAll(fresh.thermalReadings);
        d.roiHashes.addAll(fresh.roiHashes);
        expect(await runner(d).run(['doctor', '--campaign', 'c3']), 0);
      },
    );

    test('restore usa o marcador mesmo com a cópia local adulterada', () async {
      final d = device();
      await runner(d).run(['doctor', '--campaign', campaign]);
      final local = p.join(
        campaignDir,
        'sessions',
        '2',
        'settings-before.json',
      );
      File(
        local,
      ).writeAsStringSync(jsonEncode({'global/window_animation_scale': '0.5'}));
      d.log.clear();
      await runner(d).run(['doctor', '--campaign', campaign, '--restore']);
      expect(d.log, contains('settings put global window_animation_scale 1.0'));
      expect(d.log.where((c) => c.contains('0.5')), isEmpty);
      final restore = jsonDecode(
        File(p.join(campaignDir, 'sessions', '2', 'restore.json'))
            .readAsStringSync(),
      ) as Map;
      expect(restore['source'], 'aparelho');
      expect(restore['planKeysNotRestored'], isEmpty);
      expect(d.files, isNot(contains(deviceMarkerPath)));
    });

    test(
      'restore de outra campanha restaura o aparelho sem mexer nesta',
      () async {
        final d = device();
        await runner(d).run(['doctor', '--campaign', campaign]);
        newCampaign('c2');
        final code = await runner(d)
            .run(['doctor', '--campaign', 'c2', '--restore']);
        expect(code, 0);
        expect(d.files, isNot(contains(deviceMarkerPath)));
        expect(
          File(p.join(campaignDir, 'sessions', '2', 'restore.json'))
              .existsSync(),
          isFalse,
        );
      },
    );

    test('sem marcador e sem cópia local → CommandFailure', () async {
      newCampaign('vazia');
      await expectLater(
        runner(device()).run(['doctor', '--campaign', 'vazia', '--restore']),
        throwsA(isA<CommandFailure>()),
      );
    });

    test('marcador só sai quando todas as chaves voltaram', () async {
      final d = device();
      await runner(d).run(['doctor', '--campaign', campaign]);
      // O aparelho "recusa" voltar o tema.
      d.shellReplies['cmd uimode night yes'] = '';
      final code = await runner(d)
          .run(['doctor', '--campaign', campaign, '--restore']);
      expect(code, 1);
      expect(d.files, contains(deviceMarkerPath));
    });
  });

  test('aparelho errado → recusa sem tocar nas configurações', () async {
    final d = device(model: 'SM-G991B');
    await expectLater(
      runner(d).run(['doctor', '--campaign', campaign]),
      throwsA(isA<CommandFailure>()),
    );
    expect(d.log.where((c) => c.startsWith('settings')), isEmpty);
  });

  test('bateria baixa, sem modo avião e tela mexendo → sai com 1', () async {
    final d = device(battery: 60)
      ..roiHashes.clear()
      ..roiHashes.addAll(['a', 'b']);
    d.shellReplies.remove('dumpsys window');
    d.shellReplies['dumpsys window'] = _window;
    final code = await runner(
      d,
      transport: 'wifi',
    ).run(['doctor', '--campaign', campaign, '--session-kind', 'usb']);
    expect(code, 1);
    final doctor = jsonDecode(
      File(p.join(campaignDir, 'sessions', '2', 'doctor.json'))
          .readAsStringSync(),
    ) as Map;
    final failures = (doctor['failures'] as List).join('\n');
    expect(failures, contains('bateria 60%'));
    expect(failures, contains('adb por wifi'));
    expect(failures, contains('tela inicial'));
  });

  test('economia de energia, RAM Plus e Proteger bateria: falha em usb, '
      'aviso em wifi', () async {
    Future<Map<Object?, Object?>> doctor(String kind) async {
      final d = device(lowPower: '1', ramPlus: '4096', protect: '1');
      final code = await runner(
        d,
        transport: kind,
      ).run(['doctor', '--campaign', campaign, '--session-kind', kind]);
      final n = CampaignInfo.load(infoPath()).sessions.length;
      final j = jsonDecode(
        File(p.join(campaignDir, 'sessions', '$n', 'doctor.json'))
            .readAsStringSync(),
      ) as Map;
      await runner(d).run(['doctor', '--campaign', campaign, '--restore']);
      return {...j, 'code': code};
    }

    final usb = await doctor('usb');
    expect(usb['code'], 1);
    expect(
      (usb['failures'] as List).join('\n'),
      allOf([
        contains('economia de energia'),
        contains('RAM Plus ligada (4096 MB'),
        contains('Proteger bateria'),
      ]),
    );
    final wifi = await doctor('wifi');
    expect(wifi['code'], 0);
    expect(wifi['failures'], isEmpty);
    expect(
      (wifi['warnings'] as List).where(
        (w) => !(w as String).contains('policy4'),
      ),
      hasLength(3),
    );
    expect((wifi['summary'] as Map)['powerSaver'], isTrue);
  });

  test('parseSystemBars sem barra de navegação usa a altura da tela', () {
    expect(
      parseSystemBars(
        'InsetsSource id=1 type=statusBars frame=[0,0][1080,70] visible=true',
        screenHeight: 2408,
      ),
      (statusBottom: 70, navTop: 2408),
    );
  });

  group('probeVideoAndInput (pré-condições do método)', () {
    Future<List<String>> probe({required bool winscope, required String csv}) {
      final d = FakeDevice(clock: FakeClock(1000000000))
        ..writePulledFiles = true
        ..shellFallback = '';
      return probeVideoAndInput(
        d,
        readersDir: readersRoot().path,
        media: _ProbeMedia(winscope: winscope, csv: csv),
        clock: FakeClock(),
      ).then((out) {
        // Perfetto antes do vídeo; o HOME no meio; os dois parados.
        expect(d.log.first, startsWith('perfetto '));
        expect(d.log.first, contains('input_only.pbtxt'));
        expect(d.log, contains('input keyevent KEYCODE_HOME'));
        expect(d.log.where((l) => l.startsWith('input swipe')), isEmpty);
        expect(d.log, contains('kill -INT screenrecord'));
        expect(d.log.last, 'kill -TERM perfetto');
        return out;
      });
    }

    test('trilha e eventos presentes → sem falhas', () async {
      expect(await probe(winscope: true, csv: 'ts,kind\n2,queue\n'), isEmpty);
    });

    test('sem trilha Winscope ou sem eventos → falhas explícitas', () async {
      final out = await probe(winscope: false, csv: 'ts,kind\n');
      expect(out, [
        contains('trilha Winscope'),
        contains('sem eventos de entrada'),
      ]);
    });

    test('stop do vídeo falhando: o Perfetto para mesmo assim', () async {
      final d = FakeDevice(clock: FakeClock(1000000000))
        ..writePulledFiles = true
        ..shellFallback = ''
        ..failStopScreenrecord = true;
      await expectLater(
        probeVideoAndInput(
          d,
          readersDir: readersRoot().path,
          media: _ProbeMedia(winscope: true, csv: 'ts,kind\n1,queue\n'),
          clock: FakeClock(),
        ),
        throwsStateError,
      );
      expect(d.log.where((l) => l == 'kill -TERM perfetto'), hasLength(1));
    });

    test('runDoctor junta as falhas do probe', () async {
      final out = await runDoctor(
        d: device(),
        campaignDir: campaignDir,
        cfg: CampaignConfig.load(campaignYamlPath()),
        kind: 'usb',
        transport: 'usb',
        tools: (_) async => true,
        clock: FakeClock(),
        mediaProbe: (_) async => ['falha do probe'],
      );
      expect(out.failures, contains('falha do probe'));
    });
  });
}

final class _ProbeMedia implements MediaSource {
  _ProbeMedia({required this.winscope, required this.csv});

  final bool winscope;
  final String csv;

  @override
  Future<ScreenrecordMeta> screenrecordMeta(String video) async {
    if (!winscope) throw const FormatException('$noWinscopeReason: x');
    return const ScreenrecordMeta(realToBootOffsetNs: 0, frameBootNs: [1]);
  }

  @override
  Future<String> query(String trace, String sql) async => csv;

  @override
  Future<List<FrameSummary>> frames(
    String video,
    AnalysisGeometry g,
    Thresholds t, {
    required int inkLuminance,
  }) => throw UnimplementedError();

  @override
  Future<InkMask?> referenceMask(
    String image,
    AnalysisGeometry g, {
    required int inkLuminance,
  }) => throw UnimplementedError();
}
