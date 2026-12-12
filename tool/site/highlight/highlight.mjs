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
// Dark Default. Contraste medido sobre o fundo do código (claro #f3f8fc,
// escuro #12243a) com todos os blocos dos guias: menor razão 4,72:1 no claro
// e 6,22:1 no escuro (AA >= 4,5:1).
//
// Erro (JSON inválido, linguagem sem gramática no Shiki, falha do Shiki):
// mensagem no stderr e saída 1; o build falha, nunca publica sem cor.
import { bundledLanguages, createHighlighter } from 'shiki';

const themes = { light: 'github-light-default', dark: 'github-dark-default' };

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
  });
  const inner = /<code>([\s\S]*)<\/code><\/pre>$/.exec(html);
  if (!inner) fail(`saída inesperada do Shiki para ${lang}`);
  return newline ? `${inner[1]}\n` : inner[1];
});

process.stdout.write(JSON.stringify(out));
