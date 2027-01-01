# Contributing to Galley

Thanks for helping. Issues and pull requests are welcome in English or Portuguese.

## Setup

Install the Flutter SDK (the CI matrix lists the supported versions), then from the repository root:

```sh
flutter pub get
```

## Tests

```sh
flutter test --exclude-tags heavy,golden,timing   # everyday run
flutter test --tags heavy                         # slow tests
flutter test --tags golden                        # Linux only, Flutter 3.50.4
flutter test --tags timing                        # scroll smoothness harness
```

Golden images are only stable on Linux with Flutter 3.50.4; do not regenerate them elsewhere.

Before sending a pull request, also run:

```sh
flutter analyze --fatal-infos
dart format --output=none --set-exit-if-changed .
```

## Public API surface

`tool/api_surface` guards the public API. CI runs it only on Flutter 3.50.4. If your change alters the public API on purpose, update the `CHANGELOG.md` in the same pull request.

## Benchmarks and gates

Performance gates run in CI on pull requests. See the
[benchmark guide](https://github.com/EduardoSA8006/galley/blob/main/benchmark/README.md)
for how to run them locally. An intended change can be accepted only by the maintainer, with a label:

- `output-change-accepted`: the benchmark checksums changed because the output changed on purpose. A performance regression still fails.
- `perf-regression-accepted`: a performance regression is accepted. It also accepts changed checksums.

## Documentation

- English is the source. The Portuguese pages under `doc/pt-BR/` change in the same commit as their English counterpart.
- Code samples live in `doc/snippets/` and are pasted into the pages. Edit the snippet, not the pasted copy.
- Check the docs and refresh the pasted samples:

  ```sh
  dart run tool/docs/sync_snippets.dart
  (cd tool/docs_check && dart run docs_check)
  ```

- Build the documentation site locally:

  ```sh
  cd tool/site && dart run site --commit "$(git rev-parse HEAD)" --out ../../build/site
  ```

- The repository variable `DOCS_SITE_LIVE` switches how strict the site checks are. Set it to `true` once the documentation site is published, so the scheduled check fails when the site drifts from `main`. Set it back to `false` if the site is taken down or moved, so the check only warns.

## Commits

Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat(reader): ...`, `fix(layout): ...`, `docs: ...`). The maintainer writes commit messages in Portuguese, and you may too.

## Project notes

Internal design notes live in `docs/` (in Portuguese): the design specs in `docs/superpowers/specs/`, deferred items in `docs/PENDENCIAS.md`, and the current status in `docs/ESTADO.md`.

By participating you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
