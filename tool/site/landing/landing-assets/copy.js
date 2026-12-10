// Botão de copiar (D10), o único script do site. Sem JS, nada muda: o
// comando e o código continuam como texto selecionável e nenhum botão
// aparece. Os textos vêm do HTML, na língua da página: o botão mostra o
// rótulo de copiado por dois segundos e a região de status o anuncia.
(function () {
  var clipboard = !!navigator.clipboard;
  var labels = document.body.dataset;

  // Docs: um botão por bloco de código, com os rótulos do <body> (o HTML do
  // guia sai do Markdown sem botão).
  if (clipboard && labels.copyLabel) {
    document.querySelectorAll('.docs main pre > code').forEach(function (code, i) {
      var pre = code.parentElement;
      var block = document.createElement('div');
      var button = document.createElement('button');
      var status = document.createElement('span');
      code.id = code.id || 'copy-code-' + (i + 1);
      block.className = 'code-block code-scroll';
      button.type = 'button';
      button.className = 'copy';
      button.hidden = true;
      button.textContent = labels.copyLabel;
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
    var label = button.textContent;
    var timer;
    if (!source) return;
    button.hidden = false;
    button.addEventListener('click', function () {
      navigator.clipboard.writeText(source.textContent.trim()).then(function () {
        button.textContent = button.dataset.copiedLabel;
        if (status) status.textContent = button.dataset.copiedLabel;
        clearTimeout(timer);
        timer = setTimeout(function () {
          button.textContent = label;
          if (status) status.textContent = '';
        }, 2000);
      });
    });
  });
})();
