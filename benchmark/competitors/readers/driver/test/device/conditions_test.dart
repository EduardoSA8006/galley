import 'package:galley_bench_readers/src/device/conditions.dart';
import 'package:test/test.dart';

import '../support/fake_device.dart';

void main() {
  group('snapshotSettings → restoreSettings', () {
    const plan = SettingsPlan([
      SettingSpec('global', 'window_animation_scale', '0'),
      SettingSpec('system', 'show_touches', '1'),
      SettingSpec('global', 'stay_on_while_plugged_in', '2'),
    ]);

    test('chave ausente no começo → delete só para ela; put do original '
        'para as outras', () async {
      final d = FakeDevice()
        ..shellReplies['settings get global window_animation_scale'] = '1.0\n'
        ..shellReplies['settings get system show_touches'] = 'null\n'
        ..shellReplies['settings get global stay_on_while_plugged_in'] = '0\n'
        ..shellFallback = '';
      final snap = await snapshotSettings(d, plan);
      expect(snap, {
        'global/window_animation_scale': '1.0',
        'system/show_touches': null,
        'global/stay_on_while_plugged_in': '0',
      });

      await applySettings(d, plan);
      d.log.clear();
      await restoreSettings(d, snap);
      expect(d.log, [
        'settings put global window_animation_scale 1.0',
        'settings delete system show_touches',
        'settings put global stay_on_while_plugged_in 0',
      ]);
      expect(d.log.where((c) => c.startsWith('settings delete')), hasLength(1));
    });

    test('apply emite put com os valores do plano', () async {
      final d = FakeDevice()..shellFallback = '';
      await applySettings(d, plan);
      expect(d.log, [
        'settings put global window_animation_scale 0',
        'settings put system show_touches 1',
        'settings put global stay_on_while_plugged_in 2',
      ]);
    });
  });

  test('zen_mode e ui_night_mode vão por cmd (ida e volta)', () {
    expect(
      settingCommand('global/zen_mode', '1'),
      'cmd notification set_dnd priority',
    );
    expect(
      settingCommand('global/zen_mode', '0'),
      'cmd notification set_dnd off',
    );
    expect(settingCommand('secure/ui_night_mode', '1'), 'cmd uimode night no');
    expect(settingCommand('secure/ui_night_mode', '2'), 'cmd uimode night yes');
    expect(
      settingCommand('secure/ui_night_mode', null),
      'settings delete secure ui_night_mode',
    );
  });

  test('chave de configuração fora do padrão → FormatException', () {
    expect(
      () => settingCommand('global/x; reboot', '1'),
      throwsFormatException,
    );
    expect(() => settingCommand('vendor/x', '1'), throwsFormatException);
    expect(
      settingCommand('system/screen_brightness', "1; reboot"),
      "settings put system screen_brightness '1; reboot'",
    );
  });

  test('o plano da campanha tem os ajustes da §9.1 (sem show_touches)', () {
    final ids = {for (final e in SettingsPlan.campaign.entries) e.id: e.value};
    expect(ids, {
      'global/window_animation_scale': '0',
      'global/transition_animation_scale': '0',
      'global/animator_duration_scale': '1',
      'system/screen_brightness_mode': '0',
      'system/screen_brightness': '128',
      'system/screen_off_timeout': '1800000',
      'global/zen_mode': '1',
      'secure/ui_night_mode': '1',
      'global/stay_on_while_plugged_in': '2',
      // Play Protect sem verificar instalações pelo adb (Task 18).
      'global/verifier_verify_adb_installs': '0',
    });
  });

  test('committedSettings: só a lista de permissão (Task 18)', () async {
    final d = FakeDevice()
      ..shellReplies['settings list global'] =
          'device_name=Galaxy A13 de Fulano\n'
          'synced_account_name=fulano@example.com\n'
          'zen_mode=0\n'
          'low_power=1\n'
      ..shellReplies['settings list system'] =
          'next_alarm_formatted=seg 07:00\n'
          'screen_brightness=120\n'
      ..shellReplies['settings list secure'] =
          'autofill_service=com.example.senhas/.Autofill\n'
          'sms_default_application=com.example.sms\n'
          'accessibility_button_target_component=com.example.c/.S\n'
          'ui_night_mode=2\n';
    final all = await settingsListAll(d);
    expect(committedSettings(all), {
      'global/zen_mode': '0',
      'global/low_power': '1',
      'system/screen_brightness': '120',
      'secure/ui_night_mode': '2',
    });
    // O inteiro só serve à conferência local.
    expect(fingerprintOf(all).keys, contains('secure/autofill_service'));
    // Todo o plano da campanha está na lista (é o que se restaura).
    for (final e in SettingsPlan.campaign.entries) {
      expect(committedSettingKeys, contains(e.id));
    }
  });

  test('captureConditions: settings só da lista de permissão', () async {
    final d = FakeDevice()
      ..shellFallback = ''
      ..shellReplies['settings list global'] = 'low_power=1\nfoo_name=x\n'
      ..shellReplies['settings list system'] = 'show_touches=0\n'
      ..shellReplies['settings list secure'] =
          'accessibility_button_target_component=com.example.c/.S\n'
          'accessibility_enabled=1\n';
    final c = await captureConditions(d);
    expect(c['settings'], {
      'global': {'low_power': '1'},
      'system': {'show_touches': '0'},
      'secure': {'accessibility_enabled': '1'},
    });
  });

  test('fingerprintDiff aponta novas, sumidas e trocadas', () {
    expect(
      fingerprintDiff(
        {'global/a': 'x', 'global/b': 'y', 'system/c': 'z'},
        {'global/a': 'x', 'global/b': 'w', 'secure/d': 'k'},
      ),
      ['~ global/b', '+ secure/d', '- system/c'],
    );
  });

  test(
    'captureConditions não grava identificadores nem apps do usuário',
    () async {
      final d = FakeDevice()
        ..shellReplies['getprop'] =
            '[ro.product.model]: [SM-A135M]\n'
            '[ro.serialno]: [RX8T]\n'
            '[ro.build.fingerprint]: [samsung/a13]\n'
            '[persist.sys.timezone]: [America/Sao_Paulo]\n'
        ..shellReplies['settings list global'] =
            'window_animation_scale=1.0\nbluetooth_address=AA:BB\n'
            'device_name=Galaxy do Fulano\n'
        ..shellReplies['settings list system'] = 'screen_brightness=82\n'
        ..shellReplies['settings list secure'] =
            'android_id=abc\nui_night_mode=2\n'
        ..shellReplies['ps -A'] =
            'USER NAME\nroot init\nu0_a201 com.whatsapp\n'
            'u0_a300 online.eduardoalves.galleybench.galley\n'
        ..shellReplies['for z in'] = 'thermal_zone0 - -\n'
        ..shellFallback = 'dump';
      final c = await captureConditions(d);
      expect(c['getprop'], {
        'ro.product.model': 'SM-A135M',
        'ro.build.fingerprint': 'samsung/a13',
      });
      expect(c['settings'], {
        'global': {'window_animation_scale': '1.0'},
        'system': {'screen_brightness': '82'},
        'secure': {'ui_night_mode': '2'},
      });
      expect(c['ps'], {
        'processes': 3,
        'appProcesses': 2,
        'benchProcesses': ['online.eduardoalves.galleybench.galley'],
      });
      expect('$c', isNot(contains('whatsapp')));
    },
  );
}
