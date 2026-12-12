// Botão de copiar (D10), botão de tema e dica dos controles só com ícone, o
// único script externo do site. Sem JS, nada muda: o comando e o código continuam como
// texto selecionável, nenhum botão aparece e a dica (só CSS) segue valendo.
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
  var themeToggle = document.querySelector('.theme-toggle');
  if (themeToggle) {
    var syncTheme = function () {
      themeToggle.setAttribute(
        'aria-pressed',
        root.dataset.theme === 'dark' ? 'true' : 'false'
      );
    };
    themeToggle.hidden = false;
    syncTheme();
    themeToggle.addEventListener('click', function () {
      var dark = root.dataset.theme !== 'dark';
      if (dark) root.dataset.theme = 'dark';
      else delete root.dataset.theme;
      syncTheme();
      try {
        localStorage.setItem('galley-theme', dark ? 'dark' : 'light');
      } catch (e) {}
    });
  }

  var clipboard = !!navigator.clipboard;
  var labels = document.body.dataset;

  // Docs: um botão por bloco de código, com os rótulos do <body> e os ícones
  // do <template id="copy-icons"> (o HTML do guia sai do Markdown sem botão).
  var icons = document.getElementById('copy-icons');
  if (clipboard && labels.copyLabel && icons) {
    document.querySelectorAll('.docs main pre > code').forEach(function (code, i) {
      var pre = code.parentElement;
      var block = document.createElement('div');
      var button = document.createElement('button');
      var status = document.createElement('span');
      code.id = code.id || 'copy-code-' + (i + 1);
      block.className = 'code-block code-scroll';
      button.type = 'button';
      button.className = 'copy icon-btn';
      button.hidden = true;
      button.setAttribute('aria-label', labels.copyLabel);
      button.dataset.tip = labels.copyLabel;
      button.append(icons.content.cloneNode(true));
      button.dataset.copyTarget = code.id;
      button.dataset.copiedLabel = labels.copiedLabel;
      status.className = 'copy-status visually-hidden';
      status.setAttribute('role', 'status');
      status.setAttribute('aria-live', 'polite');
      pre.parentNode.insertBefore(block, pre);
      block.append(pre, button, status);
    });
  }

  // Docs: o código que rola na horizontal desce para abaixo do botão, e o
  // que rola (código ou tabela) recebe foco de teclado; o código vira uma
  // região rotulada, para o leitor de tela anunciar o que ganhou foco.
  // Refeito ao mudar a largura da janela.
  function overflows(box) {
    return box.scrollWidth > box.clientWidth;
  }
  function fit() {
    document.querySelectorAll('.docs main .code-block').forEach(function (block) {
      block.classList.remove('code-block-wide');
      block.classList.toggle('code-block-wide', overflows(block.firstElementChild));
    });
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
      navigator.clipboard.writeText(source.textContent.trim()).then(function () {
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
