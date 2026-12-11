// Resultado do CI do commit da tag, a partir da resposta da API
// `GET /repos/{r}/actions/workflows/ci.yml/runs` (o download fica no workflow).

sealed class CiVerdict {
  const CiVerdict();
}

/// A execução mais recente do commit terminou com sucesso.
final class CiOk extends CiVerdict {
  const CiOk();
}

/// O CI do commit não autoriza o lançamento; [message] diz por quê.
final class CiProblem extends CiVerdict {
  const CiProblem(this.message);
  final String message;
}

/// Veredito para o commit [sha]. Só contam execuções de `push` desse commit;
/// vale a mais nova (`run_number`, depois `run_attempt`). Só
/// `completed` + `success` passa; qualquer outra coisa é problema.
CiVerdict ciVerdict(Object? runsJson, String sha) {
  const malformed = CiProblem('resposta da API de execuções do CI inválida');
  if (runsJson is! Map || runsJson['workflow_runs'] is! List) return malformed;

  Map<Object?, Object?>? newest;
  var newestKey = (-1, -1);
  for (final run in runsJson['workflow_runs'] as List) {
    if (run is! Map) return malformed;
    final number = run['run_number'];
    final attempt = run['run_attempt'];
    if (number is! int || attempt is! int) return malformed;
    if (run['head_sha'] != sha || run['event'] != 'push') continue;
    final key = (number, attempt);
    if (key.$1 > newestKey.$1 ||
        (key.$1 == newestKey.$1 && key.$2 > newestKey.$2)) {
      newest = run;
      newestKey = key;
    }
  }

  if (newest == null) {
    return CiProblem(
      'nenhuma execução do CI para o commit $sha: o commit precisa ter '
      'passado por push na main',
    );
  }
  final status = newest['status'];
  final conclusion = newest['conclusion'];
  final url = newest['html_url'];
  if (status == 'completed' && conclusion == 'success') return const CiOk();
  if (status != 'completed') {
    return CiProblem(
      'o CI do commit $sha ainda não terminou (status: $status): espere '
      'terminar e reexecute o release.yml ($url)',
    );
  }
  return CiProblem(
    'o CI do commit $sha terminou com ${conclusion ?? 'conclusão ausente'}: '
    '$url',
  );
}
