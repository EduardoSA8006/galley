// Botão de copiar do comando de instalação (D10). Sem JS, o botão fica
// escondido e o comando continua como texto selecionável. Os textos vêm do
// HTML (data-copied-label), na língua da página.
(function () {
  if (!navigator.clipboard) return;
  document.querySelectorAll('button[data-copy-target]').forEach(function (button) {
    var source = document.getElementById(button.dataset.copyTarget);
    var status = button.parentElement.querySelector('.copy-status');
    if (!source) return;
    button.hidden = false;
    button.addEventListener('click', function () {
      navigator.clipboard.writeText(source.textContent.trim()).then(function () {
        if (status) status.textContent = button.dataset.copiedLabel;
      });
    });
  });
})();
