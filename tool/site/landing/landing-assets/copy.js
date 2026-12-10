// Botão de copiar do comando de instalação (D10). Sem JS, o botão fica
// escondido e o comando continua como texto selecionável. Os textos vêm do
// HTML (data-copied-label), na língua da página: o botão mostra o rótulo de
// copiado por dois segundos e a região de status o anuncia.
(function () {
  if (!navigator.clipboard) return;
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
