'use strict';

{
  const libraryKey = 'contour.scriptLibrary.v1';
  const maxScriptBytes = 256 * 1024;
  const editor = $('script');
  const picker = $('saved-scripts');
  const fileInput = $('script-file');
  const dialog = $('save-script-dialog');
  const nameInput = $('script-name');
  const errorMessage = $('save-script-error');
  let currentName = exampleName;
  let baseline = editor.value;

  function readLibrary() {
    const entries = JSON.parse(localStorage.getItem(libraryKey) ?? '[]');
    if (!Array.isArray(entries) || !entries.every(entry =>
      entry && typeof entry.name === 'string' && typeof entry.code === 'string')) {
      throw new Error('Invalid script library');
    }
    return entries;
  }

  function showLibrary(entries, selectedName = picker.value) {
    const sorted = [...entries].sort((a, b) => a.name.localeCompare(b.name));
    picker.replaceChildren(new Option(sorted.length ? 'Choose a saved script' : 'No saved scripts', ''));
    for (const entry of sorted) picker.add(new Option(entry.name, entry.name));
    picker.value = sorted.some(entry => entry.name === selectedName) ? selectedName : '';
    picker.disabled = !sorted.length;
    $('load-script').disabled = !picker.value;
  }

  function refreshLibrary() {
    try {
      showLibrary(readLibrary());
    } catch {
      showLibrary([]);
    }
  }

  function openScript(name, code, message) {
    if (editor.value !== baseline && editor.value !== code &&
        !confirm('Replace the unsaved changes in the script editor?')) return;
    editor.value = baseline = code;
    currentName = name;
    editor.focus();
    status(message);
  }

  function checkSize(code) {
    if (new Blob([code]).size > maxScriptBytes) throw new Error('Scripts can be up to 256 KB.');
  }

  picker.onchange = () => { $('load-script').disabled = !picker.value; };
  $('load-script').onclick = () => {
    try {
      const entries = readLibrary();
      const entry = entries.find(script => script.name === picker.value);
      if (entry) openScript(entry.name, entry.code, 'Loaded “' + entry.name + '”.');
      else {
        showLibrary(entries);
        status('That script is no longer available.');
      }
    } catch {
      status('The browser could not open the script library.');
    }
  };

  $('save-script').onclick = () => {
    nameInput.value = currentName;
    errorMessage.hidden = true;
    dialog.showModal();
    nameInput.select();
  };
  $('cancel-save-script').onclick = () => dialog.close();
  $('save-script-form').onsubmit = event => {
    event.preventDefault();
    const name = nameInput.value.trim();
    const code = editor.value;
    errorMessage.hidden = true;
    try {
      if (!name) throw new Error('Enter a script name.');
      checkSize(code);
    } catch (error) {
      errorMessage.textContent = error.message;
      errorMessage.hidden = false;
      return;
    }
    try {
      const entries = readLibrary();
      const existing = entries.find(entry => entry.name === name);
      if (existing && existing.code !== code && !confirm('Replace the saved script “' + name + '”?')) return;
      const updated = [...entries.filter(entry => entry.name !== name), {name, code}];
      localStorage.setItem(libraryKey, JSON.stringify(updated));
      baseline = code;
      currentName = name;
      showLibrary(updated, name);
      dialog.close();
      status('Saved “' + name + '”.');
    } catch {
      errorMessage.textContent = 'The browser could not save the script. Export a .js file to keep a copy.';
      errorMessage.hidden = false;
    }
  };

  $('import-script').onclick = () => fileInput.click();
  fileInput.onchange = async () => {
    const file = fileInput.files[0];
    fileInput.value = '';
    if (!file) return;
    if (file.size > maxScriptBytes) {
      status('Scripts can be up to 256 KB.');
      return;
    }
    try {
      const code = await file.text();
      const name = file.name.replace(/\.(?:m?js|txt)$/i, '').trim().slice(0, 80);
      openScript(name, code, 'Imported “' + file.name + '” into the editor.');
    } catch {
      status('The selected script file could not be read.');
    }
  };

  $('export-script').onclick = () => {
    const name = currentName.replace(/\.(?:m?js|txt)$/i, '').replace(/[^\p{L}\p{N} _.-]/gu, '-').trim();
    download(new Blob([editor.value], {type:'text/javascript;charset=utf-8'}), 'js', name || 'contour-script');
    status('Script exported.');
  };

  window.addEventListener('storage', event => {
    if (event.key === libraryKey || event.key === null) refreshLibrary();
  });
  refreshLibrary();
}
