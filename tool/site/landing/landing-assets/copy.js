// Botão de copiar (D10), botão de tema e dica dos controles só com ícone, o
// único script externo do site. Sem JS, nada muda: o comando e o código continuam como
// texto selecionável, nenhum botão aparece e a dica (só CSS) segue valendo.
// Os botões de copiar já vêm no HTML, escondidos (comandos da landing e a
// barra da moldura de cada bloco de código); com a área de transferência,
// aparecem e copiam só o texto do alvo (o <code>, sem a aba), tirando só a
// quebra de linha final (a indentação da primeira linha fica).
// Os textos vêm do HTML, na língua da página: o botão troca o ícone de copiar
// pelo de certo (data-copied) e a dica pelo rótulo de copiado por dois
// segundos, e a região de status o anuncia. O nome do botão (aria-label) não
// muda.
(function () {
  // Esc fecha a dica sem mexer o ponteiro nem o foco (WCAG 1.4.13); ela
  // volta quando o ponteiro ou o foco vão para outro controle (mexer dentro
  // do mesmo, por cima do svg, por exemplo, não a reabre).
  var root = document.documentElement;
  var dismissed = null;
  function tipOf(node) {
    return (node && node.closest && node.closest('[data-tip]')) || node;
  }
  document.addEventListener('keydown', function (event) {
    if (event.key !== 'Escape') return;
    dismissed = tipOf(document.querySelector('[data-tip]:hover')) ||
      tipOf(document.activeElement);
    root.classList.add('tips-off');
  });
  ['pointerover', 'focusin'].forEach(function (type) {
    document.addEventListener(type, function (event) {
      if (tipOf(event.target) === dismissed) return;
      dismissed = null;
      root.classList.remove('tips-off');
    });
  });

  // Tema: o botão nasce escondido (sem JS o site fica no claro). Alterna
  // data-theme no <html> (ausente = claro; o CSS cuida de color-scheme), e
  // grava "dark" ou "light" na chave que o script do <head> lê. Storage
  // que lança (bloqueado, modo privado) não impede a troca na página.
  // O nome (aria-label) não muda; a dica descreve o que o clique faz: no
  // claro, "tema escuro"; no escuro, "tema claro" (data-tip-pressed).
  var themeToggle = document.querySelector('.theme-toggle');
  if (themeToggle) {
    var tipLight = themeToggle.dataset.tip;
    var syncTheme = function () {
      var dark = root.dataset.theme === 'dark';
      themeToggle.setAttribute('aria-pressed', dark ? 'true' : 'false');
      themeToggle.dataset.tip = dark ? themeToggle.dataset.tipPressed : tipLight;
    };
    themeToggle.hidden = false;
    syncTheme();
    var switchTheme = function () {
      var dark = root.dataset.theme !== 'dark';
      if (dark) root.dataset.theme = 'dark';
      else delete root.dataset.theme;
      syncTheme();
      try {
        localStorage.setItem('galley-theme', dark ? 'dark' : 'light');
      } catch (e) {}
    };
    // A troca passa pela tela em placas inclinadas (View Transition, desenhada
    // em site.css). Sem a API, ou para quem pediu menos movimento, é direta.
    // Um clique no meio da passagem encerra a anterior: a classe só sai com a
    // última.
    var wipes = 0;
    themeToggle.addEventListener('click', function () {
      if (!document.startViewTransition ||
          window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
        switchTheme();
        return;
      }
      wipes++;
      var done = function () {
        if (--wipes === 0) root.classList.remove('theme-wipe');
      };
      // A classe entra depois da foto do tema antigo, para o ícone dele não
      // começar a girar.
      document.startViewTransition(function () {
        root.classList.add('theme-wipe');
        switchTheme();
      }).finished.then(done, done);
    });
  }

  var clipboard = !!navigator.clipboard;
  var labels = document.body.dataset;

  // Docs: o que rola na horizontal (o <pre> da moldura ou uma tabela)
  // recebe foco de teclado; o código vira uma região rotulada, para o leitor
  // de tela anunciar o que ganhou foco. A barra da moldura fica fora do
  // <pre> e não rola. Refeito ao mudar a largura da janela.
  function overflows(box) {
    return box.scrollWidth > box.clientWidth;
  }
  function fit() {
    document.querySelectorAll('.docs main pre, .docs main table').forEach(function (box) {
      var region = box.tagName === 'PRE';
      if (overflows(box)) {
        box.tabIndex = 0;
        if (region) {
          box.setAttribute('role', 'region');
          box.setAttribute('aria-label', labels.codeLabel);
        }
      } else {
        box.removeAttribute('tabindex');
        if (region) {
          box.removeAttribute('role');
          box.removeAttribute('aria-label');
        }
      }
    });
  }
  if (document.body.classList.contains('docs')) {
    fit();
    // A Galley Mono chega depois (font-display: swap) e muda as larguras.
    if (document.fonts) document.fonts.ready.then(fit);
    window.addEventListener('resize', fit);
  }

  if (!clipboard) return;
  document.querySelectorAll('button[data-copy-target]').forEach(function (button) {
    var source = document.getElementById(button.dataset.copyTarget);
    var status = button.parentElement.querySelector('.copy-status');
    var tip = button.dataset.tip;
    var timer;
    if (!source) return;
    button.hidden = false;
    button.addEventListener('click', function () {
      navigator.clipboard.writeText(source.textContent.replace(/\n$/, '')).then(function () {
        button.dataset.copied = 'true';
        button.dataset.tip = button.dataset.copiedLabel;
        if (status) status.textContent = button.dataset.copiedLabel;
        clearTimeout(timer);
        timer = setTimeout(function () {
          delete button.dataset.copied;
          button.dataset.tip = tip;
          if (status) status.textContent = '';
        }, 2000);
      });
    });
  });
})();
