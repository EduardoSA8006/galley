[English](../en/performance.md)

# Desempenho

## Orçamento por quadro

O Galley procura gastar no máximo 4 ms de trabalho por quadro no isolate da interface. O layout e a preparação da pintura rodam em fatias que cabem nesse orçamento, para que viradas de página, rolagem e troca de tema acompanhem a tela. Enquanto a página pedida não fica pronta, a atual continua na tela; depois de uns 300 ms, `isRepaginating` vira `true` (veja [Leitura](reading.md)).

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

O Galley acrescenta cerca de 3 MiB a um APK Android de release (arm64) que usa o leitor completo. Isso inclui os padrões de hifenização embutidos.

## Hifenização

O Galley traz padrões embutidos para português, inglês (os padrões dos EUA, usados em todas as variantes do inglês), espanhol, francês e alemão (ortografia de 1996, usada também para `de-1901` e `de-CH`). O texto é hifenizado onde o CSS diz `hyphens: auto`, o que a preferência `hyphenation` pode ligar ou desligar (veja [Temas e preferências](themes-and-preferences.md)). O idioma vem do `lang` do elemento, senão do idioma do livro. Texto em outros idiomas não é hifenizado, e um diagnóstico `layout.hyphenationUnavailable` avisa.

## Medições

Os benchmarks, os números deles (abertura, viradas de página, rolagem, troca de tema, memória) e a medição de tamanho estão descritos no [`benchmark/README.md`](../../benchmark/README.md).
