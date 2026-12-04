import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:galley_bench_readers/src/commands/analyze_command.dart';
import 'package:galley_bench_readers/src/commands/build_command.dart';
import 'package:galley_bench_readers/src/commands/calibrate_command.dart';
import 'package:galley_bench_readers/src/commands/campaign_command.dart';
import 'package:galley_bench_readers/src/commands/chars_command.dart';
import 'package:galley_bench_readers/src/commands/command_failure.dart';
import 'package:galley_bench_readers/src/commands/doctor_command.dart';
import 'package:galley_bench_readers/src/commands/install_command.dart';
import 'package:galley_bench_readers/src/commands/pack_command.dart';
import 'package:galley_bench_readers/src/commands/prepare_books_command.dart';
import 'package:galley_bench_readers/src/commands/report_command.dart';
import 'package:galley_bench_readers/src/commands/run_command.dart';
import 'package:galley_bench_readers/src/commands/video_command.dart';

/// Driver do comparativo de leitores:
/// `dart run bin/bench_readers.dart <comando> [opções]`.
Future<void> main(List<String> args) async {
  final runner =
      CommandRunner<int>(
          'bench_readers',
          'Comparativo do Galley contra outros leitores EPUB Flutter.',
        )
        ..addCommand(BuildCommand())
        ..addCommand(CampaignCommand())
        ..addCommand(PrepareBooksCommand())
        ..addCommand(DoctorCommand())
        ..addCommand(InstallCommand())
        ..addCommand(CalibrateCommand())
        ..addCommand(CharsCommand())
        ..addCommand(RunCommand())
        ..addCommand(AnalyzeCommand())
        ..addCommand(ReportCommand())
        ..addCommand(VideoCommand())
        ..addCommand(PackCommand());
  try {
    exitCode = await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    stderr.writeln(e);
    exitCode = 64;
  } on CommandFailure catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } on FormatException catch (e) {
    stderr.writeln('Erro de formato: ${e.message}');
    exitCode = 1;
  }
}
