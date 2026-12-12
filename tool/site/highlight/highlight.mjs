// Realce de código do site do Galley, na geração (chamado pelo
// `tool/site/lib/src/highlight.dart`, uma vez por build).
//
// Entrada (stdin): JSON `[{"lang": "dart", "code": "..."}, ...]`.
// Saída (stdout): JSON `["<span class=\"line\">...", ...]`, um HTML por bloco
// e na mesma ordem: só o conteúdo do `<code>` (o `<pre>` é do gerador), com o
// texto visível idêntico ao código (inclusive a quebra de linha final).
//
// Tema duplo sem cor padrão (`defaultColor: false`): cada token leva
// `--shiki-light`/`--shiki-dark` (e `-font-style`/`-font-weight`) e o
// `site.css` escolhe pelo `data-theme`. Temas: GitHub Light Default e GitHub
// Dark Default, com três cores do claro escurecidas (`colorReplacements`)
// para AA (>= 4,5:1) sobre o fundo do código claro (#f3f8fc) e sobre a
// seleção clara (#cdeefe): comentário #6E7781 (4,25:1 no fundo) -> #59636E
// (5,72:1; 5,02:1 na seleção), vermelho #CF222E (4,40:1 na seleção) ->
// #C4212C (5,45:1; 4,79:1) e roxo #8250DF (4,15:1 na seleção) -> #7A45D6
// (5,38:1; 4,73:1). O escuro passa sem troca sobre #12243a. O teste de
// integração do `highlight_test.dart` mede todo token dos guias e da landing
// (hoje: menor razão 5,38:1 no claro, 4,73:1 na seleção, 5,10:1 no escuro).
//
// Erro (JSON inválido, linguagem sem gramática no Shiki, falha do Shiki):
// mensagem no stderr e saída 1; o build falha, nunca publica sem cor.
import { bundledLanguages, createHighlighter } from 'shiki';

const themes = { light: 'github-light-default', dark: 'github-dark-default' };

// Trocas de cor por tema (ver o cabeçalho): chaves em minúsculas.
const colorReplacements = {
  'github-light-default': {
    '#6e7781': '#59636e',
    '#cf222e': '#c4212c',
    '#8250df': '#7a45d6',
  },
};

function fail(message) {
  process.stderr.write(`highlight.mjs: ${message}\n`);
  process.exit(1);
}

async function readStdin() {
  const chunks = [];
  for await (const chunk of process.stdin) chunks.push(chunk);
  return Buffer.concat(chunks).toString('utf8');
}

let blocks;
try {
  blocks = JSON.parse(await readStdin());
} catch (e) {
  fail(`JSON inválido no stdin: ${e.message}`);
}
if (!Array.isArray(blocks) ||
    !blocks.every((b) => b && typeof b.lang === 'string' && typeof b.code === 'string')) {
  fail('esperada uma lista de {"lang": string, "code": string}');
}

const langs = [...new Set(blocks.map((b) => b.lang))].sort();
const unknown = langs.filter((l) => !Object.hasOwn(bundledLanguages, l));
if (unknown.length > 0) {
  fail(`linguagem sem gramática no Shiki: ${unknown.join(', ')}`);
}

const highlighter = await createHighlighter({
  themes: Object.values(themes),
  langs,
});

const out = blocks.map(({ lang, code }) => {
  // O Shiki não conserva a quebra de linha final: tira e devolve no fim.
  const newline = code.endsWith('\n');
  const html = highlighter.codeToHtml(newline ? code.slice(0, -1) : code, {
    lang,
    themes,
    defaultColor: false,
    colorReplacements,
  });
  const inner = /<code>([\s\S]*)<\/code><\/pre>$/.exec(html);
  if (!inner) fail(`saída inesperada do Shiki para ${lang}`);
  return newline ? `${inner[1]}\n` : inner[1];
});

process.stdout.write(JSON.stringify(out));
