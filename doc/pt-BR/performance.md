[English](../en/performance.md)

# Desempenho

## Orçamento por quadro

O Galley procura gastar no máximo 4 ms de trabalho por quadro no isolate da interface. O layout e a preparação da pintura rodam em fatias que cabem nesse orçamento, para que viradas de página, rolagem e troca de tema acompanhem a tela. Enquanto a página pedida não fica pronta, a atual continua na tela; depois de uns 300 ms, `isRepaginating` vira `true` (veja [Leitura](reading.md)).

Um capítulo é posto desde o começo. No modo `scroll`, o texto aparece assim que a posição de leitura está pronta, mas abrir um livro, ou saltar, no fundo de um capítulo longo espera tudo o que vem antes desse ponto.

## O worker

Cada livro aberto num `GalleyController` tem o seu próprio isolate de longa duração, o worker. Ele lê os arquivos dos capítulos, casa o CSS, calcula os estilos e monta as caixas de layout; o isolate da interface as recebe e pagina e pinta as páginas, em fatias.

- Prefira `EpubBook.open(path)` para livros grandes: o worker reabre o arquivo pelo caminho. Com `EpubBook.fromBytes`, o worker recebe uma cópia própria dos bytes, enviada em pedaços de 4 MiB.
- Os padrões de hifenização de um idioma são montados uma vez por processo, fora do isolate da interface, na primeira vez que um livro precisa deles.
- `EpubBook.readInfo` não usa o worker; para varrer uma biblioteca, rode-o com `Isolate.run` (veja [Metadados e estante](metadata-and-shelf.md)).

## Apps Linux

Por padrão, o embedder GTK do Flutter roda a interface na thread da plataforma, e o desenho da janela custa de 8 a 95 ms por quadro. Isso aparece como engasgos em qualquer app, não só no Galley. No `linux/runner/my_application.cc` do app, logo depois do `fl_dart_project_new()`, peça uma thread própria para a interface:

```c
fl_dart_project_set_ui_thread_policy(
    project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);
```

## Tamanho do app

Medido num build Android de release (arm64) que usa o leitor completo, padrões de hifenização embutidos incluídos:

- **Pior caso**, um app que não tem nada além de um `Text` fora o leitor: o Galley acrescenta cerca de @@MEDIR@@ MiB de código instalado (o `libapp.so`, descomprimido).
- **Um app Material típico** (`MaterialApp`, `Scaffold`, listas, diálogos, campos de texto), que já tem boa parte do código de rolagem e de gestos que o leitor usa: cerca de @@MEDIR@@ MiB instalados.
- **Download** (a loja comprime o APK): cerca de @@MEDIR@@ MiB no pior caso e cerca de @@MEDIR@@ MiB no app Material.

Compile o app de release com `--obfuscate --split-debug-info=<dir>`: isso tira os nomes de símbolos e parte das tabelas de stack trace, e reduz a parte do Galley em mais uns @@MEDIR@@ MiB.

## Hifenização

O Galley traz padrões embutidos para português, inglês (os padrões dos EUA, usados em todas as variantes do inglês), espanhol, francês e alemão (ortografia de 1996, usada também para `de-1901` e `de-CH`). O texto é hifenizado onde o CSS diz `hyphens: auto`, o que a preferência `hyphenation` pode ligar ou desligar (veja [Temas e preferências](themes-and-preferences.md)). O idioma vem do `lang` do elemento, senão do idioma do livro. Texto em outros idiomas não é hifenizado, e um diagnóstico `layout.hyphenationUnavailable` avisa.

Uma palavra mais larga que a linha tem de ser partida de qualquer modo, então quebra numa sílaba, com hífen, sejam quais forem o `hyphens` e a preferência. Sem padrões para o idioma, e em endereços da web, e-mails, números e código, ela é partida entre caracteres, sem hífen e sem deixar uma letra sozinha quando a linha permite. O hífen inserido não faz parte do texto: seleção, cópia, busca, fala e leitores de tela não o veem.

## Tabelas ampliadas

O `GalleyTableView` prepara a tabela em fatias entre os quadros, como o leitor. Medido num computador, em build de profile (AOT), não num celular:

- **1.800 células**: de 1,3 a 3,2 s para aparecer, quase tudo de espera entre os quadros. Montar o quadro mais lento levou no máximo 7,3 ms, e a memória cresceu até 13 MiB.
- **12.000 células**: cerca de 10 s para aparecer, com um passo de 63 a 70 ms, que pode engasgar uma animação uma vez. Pela nossa estimativa, um passo deixa de caber num quadro a partir de umas 3.000 células.

Mostre um indicador de progresso no `placeholder`.

## Medições

Os benchmarks, os números deles (abertura, viradas de página, rolagem, troca de tema, memória) e a medição de tamanho estão descritos no [`benchmark/README.md`](../../benchmark/README.md).
