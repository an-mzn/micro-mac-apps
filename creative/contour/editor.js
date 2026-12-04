'use strict';

const $ = id => document.getElementById(id);
const canvas = $('canvas');
const referenceWidth = canvas.width;
const referenceHeight = canvas.height;
const dimensionInputs = [$('canvas-width'), $('canvas-height')];
const view = {
  x:0, y:0, background:$('background-color').value, stroke:$('stroke-color').value,
  thickness:$('stroke-thickness').valueAsNumber, magnetism:$('fluid-magnetism').valueAsNumber
};
const limit = 64;
const toolButtons = {v:'select', c:'draw', l:'line'};
let shapes = [];
const undoStack = [];
const redoStack = [];
const historyLimit = 100;
let tracks = [];
let seconds = 0;
let time = 0;
let mode = 'drawing';
let tool = 'circle';
let selected = null;
let copiedShape = null;
let gesture = null;
let playback = null;
let recorder = null;
let liveCapture = null;
let runningScript = false;
let recordingScript = false;
let renderStage;
let renderExport;
let exportCanvas;
const status = message => { $('status').textContent = message; };
$('script').value = example;

function visibleShapes() {
  if (mode === 'script') return tracks.map(track => sample(track, time)).filter(Boolean);
  return gesture?.draft ? [...shapes, gesture.draft] : shapes;
}

function render() {
  renderStage?.(visibleShapes(), view);
  canvas.classList.toggle('is-moving', !!gesture?.original && !!gesture.dragged);
  const overlay = $('selection');
  overlay.replaceChildren();
  if (mode === 'drawing' && selected && !gesture?.draft && !recorder) {
    const mark = document.createElementNS('http://www.w3.org/2000/svg', selected.type);
    const attrs = selected.type === 'circle'
      ? {cx:selected.x, cy:selected.y, r:selected.r + Math.max(5, view.thickness / 2 + 2)}
      : {x1:selected.x, y1:selected.y, x2:selected.x2, y2:selected.y2};
    for (const [key, value] of Object.entries(attrs)) mark.setAttribute(key, value);
    mark.setAttribute('fill','none');
    mark.setAttribute('stroke','currentColor');
    mark.setAttribute('stroke-width','2');
    mark.setAttribute('stroke-dasharray','4 5');
    overlay.append(mark);
  }
  $('seek').value = time;
  $('time').textContent = time.toFixed(2) + ' / ' + seconds.toFixed(2) + ' s';
  const canEdit = mode === 'drawing' && !gesture;
  $('undo').disabled = !canEdit || !undoStack.length;
  $('redo').disabled = !canEdit || !redoStack.length;
  const selectedColor = $('selected-color');
  selectedColor.disabled = !canEdit || !selected;
  const color = canEdit ? selected?.color ?? view.stroke : view.stroke;
  if (selectedColor.value !== color) selectedColor.value = color;
  for (const input of dimensionInputs) input.disabled = !!recorder || !!gesture;
}

function snapshotDrawing() {
  return {shapes:shapes.map(shape => ({...shape})), selection:shapes.indexOf(selected)};
}

function rememberEdit(before) {
  undoStack.push(before);
  if (undoStack.length > historyLimit) undoStack.shift();
  redoStack.length = 0;
}

function restoreEdit(from, to) {
  if (mode !== 'drawing' || gesture || !from.length) return;
  to.push(snapshotDrawing());
  const previous = from.pop();
  shapes = previous.shapes;
  selected = shapes[previous.selection] ?? null;
  $('menu').hidden = true;
  render();
  canvas.focus();
}

$('undo').onclick = () => restoreEdit(undoStack, redoStack);
$('redo').onclick = () => restoreEdit(redoStack, undoStack);

function point(event) {
  const box = canvas.getBoundingClientRect();
  return {x:view.x + (event.clientX-box.left)*canvas.width/box.width, y:view.y + (event.clientY-box.top)*canvas.height/box.height};
}

function segmentDistance(shape, p) {
  const dx = shape.x2-shape.x, dy = shape.y2-shape.y;
  const along = Math.max(0, Math.min(1, ((p.x-shape.x)*dx+(p.y-shape.y)*dy) / (dx*dx+dy*dy || 1)));
  return Math.hypot(p.x-shape.x-along*dx, p.y-shape.y-along*dy);
}

function hit(p) {
  const tolerance = Math.max(view.thickness / 2, 7 * canvas.width / canvas.getBoundingClientRect().width);
  const front = [...shapes].reverse();
  return front.find(shape => (shape.type === 'line' ? segmentDistance(shape,p) :
    Math.abs(Math.hypot(p.x-shape.x,p.y-shape.y)-shape.r)) <= tolerance)
    ?? front.find(shape => shape.type === 'circle' && Math.hypot(p.x-shape.x,p.y-shape.y) <= shape.r);
}

canvas.addEventListener('pointerdown', event => {
  if (event.button !== 0 || !event.isPrimary || mode !== 'drawing') return;
  canvas.focus();
  $('menu').hidden = true;
  const start = point(event);
  const before = snapshotDrawing();
  const target = hit(start) ?? null;
  if (tool === 'select') selected = target;
  const original = target && target === selected ? {...target} : null;
  gesture = {start, before, target, original, clientX:event.clientX, clientY:event.clientY};
  canvas.setPointerCapture(event.pointerId);
  render();
});
function translateShape(shape, dx, dy) {
  const translated = {...shape, x:shape.x + dx, y:shape.y + dy};
  if (shape.type === 'line') {
    translated.x2 = shape.x2 + dx;
    translated.y2 = shape.y2 + dy;
  }
  return translated;
}

function canAddShape() {
  if (shapes.length < limit) return true;
  status('The drawing holds up to ' + limit + ' shapes.');
  return false;
}

function updateGesture(event) {
  const distance = Math.hypot(event.clientX-gesture.clientX,event.clientY-gesture.clientY);
  if (!gesture.dragged && distance < 3) return;
  gesture.dragged = true;
  gesture.draft = null;
  const {start, original} = gesture;
  const p = point(event);
  let dx = p.x - start.x;
  let dy = p.y - start.y;
  if (event.shiftKey && (original || tool === 'line')) {
    if (Math.abs(dx) >= Math.abs(dy)) dy = 0;
    else dx = 0;
  }

  if (original) {
    if (event.altKey) {
      Object.assign(selected, original);
      if (distance >= 3 && canAddShape()) gesture.draft = translateShape(original, dx, dy);
    } else {
      Object.assign(selected, translateShape(original, dx, dy));
    }
  } else if (tool !== 'select' && distance >= 3 && canAddShape()) {
    gesture.draft = tool === 'circle'
      ? {type:tool, ...start, opacity:1, r:Math.hypot(dx,dy)}
      : {type:tool, ...start, opacity:1, x2:start.x+dx, y2:start.y+dy};
  }
}

canvas.addEventListener('pointermove', event => {
  if (!gesture || !canvas.hasPointerCapture(event.pointerId)) return;
  updateGesture(event);
  render();
});
canvas.addEventListener('pointerup', event => {
  if (!gesture || !canvas.hasPointerCapture(event.pointerId)) return;
  updateGesture(event);
  if (gesture.draft || (gesture.original &&
      (selected.x !== gesture.original.x || selected.y !== gesture.original.y))) {
    rememberEdit(gesture.before);
  }
  if (gesture.draft) {
    shapes.push(gesture.draft);
    selected = gesture.original ? gesture.draft : null;
  } else if (!gesture.dragged) {
    selected = gesture.target;
  }
  gesture = null;
  render();
});
function cancelGesture() {
  if (!gesture) return;
  if (gesture.original && selected) Object.assign(selected, gesture.original);
  selected = shapes[gesture.before.selection] ?? null;
  gesture = null;
  render();
}
canvas.addEventListener('pointercancel', cancelGesture);
canvas.addEventListener('lostpointercapture', () => { if (gesture) cancelGesture(); });

function removeSelected() {
  if (!selected || gesture || mode !== 'drawing') return;
  rememberEdit(snapshotDrawing());
  shapes.splice(shapes.indexOf(selected),1);
  selected = null;
  $('menu').hidden = true;
  render();
  canvas.focus();
}
canvas.addEventListener('contextmenu', event => {
  if (mode !== 'drawing' || gesture) return;
  event.preventDefault();
  selected = hit(point(event)) ?? selected;
  render();
  if (!selected) return;
  const menu = $('menu');
  menu.hidden = false;
  menu.style.left = Math.max(0, Math.min(event.clientX, innerWidth-menu.offsetWidth))+'px';
  menu.style.top = Math.max(0, Math.min(event.clientY, innerHeight-menu.offsetHeight))+'px';
  menu.focus();
});
document.addEventListener('pointerdown', event => {
  if (event.target !== $('menu')) $('menu').hidden = true;
});
document.addEventListener('keydown', event => {
  if (event.defaultPrevented || event.isComposing || $('save-script-dialog').open ||
      event.target.closest('textarea,input,select,[contenteditable]')) return;

  if ($('export-options').matches(':popover-open')) return;

  const command = (event.metaKey || event.ctrlKey) && !event.altKey;
  const key = event.key.toLowerCase();
  if (command && mode === 'drawing' && (key === 'z' || (event.ctrlKey && key === 'y'))) {
    event.preventDefault();
    if (event.repeat) return;
    if (event.shiftKey || key === 'y') restoreEdit(redoStack, undoStack);
    else restoreEdit(undoStack, redoStack);
    return;
  }

  if (command && !event.shiftKey && mode === 'drawing' && !gesture) {
    if (key === 'c' && selected && !window.getSelection()?.toString()) {
      event.preventDefault();
      copiedShape = {...selected};
      status('Shape copied.');
      return;
    }
    if (key === 'v' && copiedShape) {
      event.preventDefault();
      if (!event.repeat && canAddShape()) {
        rememberEdit(snapshotDrawing());
        selected = translateShape(copiedShape, 16, 16);
        shapes.push(selected);
        copiedShape = {...selected};
        render();
        canvas.focus();
      }
      return;
    }
  }

  if (event.metaKey || event.ctrlKey || event.altKey) return;
  if (event.key === 'Escape') {
    if (!$('menu').hidden) {
      $('menu').hidden = true;
      canvas.focus();
    } else if (gesture) {
      cancelGesture();
    } else if (selected && mode === 'drawing') {
      selected = null;
      render();
    }
  } else if (['Backspace','Delete'].includes(event.key) && selected && mode === 'drawing') {
    event.preventDefault();
    removeSelected();
  } else if (Object.hasOwn(toolButtons, key) && !event.shiftKey && !gesture) {
    event.preventDefault();
    if (!event.repeat) $(toolButtons[key]).click();
  } else if (event.code === 'Space' && mode === 'script' && !recordingScript &&
      !event.target.closest('button,summary,a')) {
    event.preventDefault();
    if (!event.repeat) togglePlayback();
  }
});
$('menu').onclick = removeSelected;
function drawingMode() {
  if (recordingScript) return;
  pause();
  mode = 'drawing';
  time = seconds = 0;
  $('play').disabled = $('seek').disabled = $('drawing').disabled = true;
  render();
}
$('drawing').onclick = drawingMode;
for (const [id, type] of [['select','select'],['draw','circle'],['line','line']]) {
  $(id).onclick = () => {
    if (recordingScript || gesture) return;
    tool = type;
    canvas.dataset.tool = tool;
    for (const button of Object.values(toolButtons)) {
      $(button).setAttribute('aria-pressed', String(button === id));
    }
    drawingMode();
    canvas.focus();
  };
}

$('run').onclick = () => {
  if (recorder || runningScript || !renderStage) return;
  $('run').disabled = true;
  status('Running script…');
  runningScript = true;
  compileChoreography($('script').value, limit).then(result => {
    if (recorder) return;
    if (gesture) cancelGesture();
    pause();
    ({tracks,seconds} = result);
    mode = 'script';
    time = 0;
    $('seek').max = seconds;
    $('seek').disabled = $('play').disabled = $('drawing').disabled = false;
    render();
    play();
    if (document.activeElement === $('run')) canvas.focus();
    status(result.tracks.length + ' shapes · ' + result.seconds + ' seconds');
  }).catch(error => status(error.message)).finally(() => {
    runningScript = false;
    $('run').disabled = !!recorder;
  });
};

function updatePlaybackButton(playing) {
  const button = $('play');
  const action = playing ? 'Pause' : 'Play';
  button.classList.toggle('is-playing', playing);
  button.setAttribute('aria-label', action);
  button.title = action + ' (Space)';
}

function pause() {
  if (playback !== null) cancelAnimationFrame(playback);
  playback = null;
  updatePlaybackButton(false);
}
function play() {
  pause();
  if (time >= seconds) time = 0;
  const origin = performance.now() - time * 1000;
  updatePlaybackButton(true);
  function tick(now) {
    const elapsed = Math.max(0, (now-origin)/1000);
    const loop = $('loop').checked && !recordingScript;
    time = loop ? elapsed % seconds : Math.min(seconds, elapsed);
    render();
    if (!loop && elapsed >= seconds) {
      pause();
      if (recordingScript && recorder?.state === 'recording') recorder.stop();
    } else playback = requestAnimationFrame(tick);
  }
  playback = requestAnimationFrame(tick);
}
function togglePlayback() {
  if (playback === null) play();
  else pause();
}
$('play').onclick = togglePlayback;
$('seek').oninput = () => { pause(); time = Number($('seek').value); render(); };

function download(blob, extension, name = 'contour-' + new Date().toISOString().replace(/[:.]/g,'-')) {
  const link = document.createElement('a');
  const url = URL.createObjectURL(blob);
  link.href = url;
  link.download = name + '.' + extension;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}
function resizeCanvas(width, height) {
  if (recorder || gesture || (canvas.width === width && canvas.height === height)) return;
  if (canvas.width !== width) canvas.width = width;
  if (canvas.height !== height) canvas.height = height;
  view.x = (referenceWidth - width) / 2;
  view.y = (referenceHeight - height) / 2;
  $('selection').setAttribute('viewBox', [view.x, view.y, width, height].join(' '));
  const ratio = width / height;
  canvas.parentElement.style.setProperty('--ratio', ratio);
  canvas.parentElement.style.setProperty('--frame-width', 'calc(max(260px, 100dvh - 265px) * ' + ratio + ')');
  render();
}

for (const [index, input] of dimensionInputs.entries()) {
  input.addEventListener('focus', () => input.select());
  input.addEventListener('input', () => {
    const value = Number(input.value);
    const valid = /^\d{2,4}$/.test(input.value) && value >= 64 && value <= 2160;
    if (!valid) {
      input.setAttribute('aria-invalid', 'true');
      return;
    }
    input.removeAttribute('aria-invalid');
    if (index === 0) resizeCanvas(value, canvas.height);
    else resizeCanvas(canvas.width, value);
  });
  input.addEventListener('blur', () => {
    input.value = index === 0 ? canvas.width : canvas.height;
    input.removeAttribute('aria-invalid');
  });
  input.addEventListener('keydown', event => {
    if (event.key === 'Enter') input.blur();
  });
}

for (const [id, field, unit] of [
  ['stroke-thickness','thickness',' px'], ['fluid-magnetism','magnetism','%']
]) {
  const control = $(id);
  control.oninput = () => {
    view[field] = control.valueAsNumber;
    $(id + '-value').value = control.value + unit;
    control.setAttribute('aria-valuetext', control.value + unit);
    render();
  };
}
for (const [id, field] of [['background-color','background'], ['stroke-color','stroke']]) {
  $(id).oninput = () => {
    view[field] = $(id).value;
    render();
  };
}
$('selected-color').onchange = () => {
  if (mode !== 'drawing' || !selected || gesture) return;
  const color = $('selected-color').value;
  if (color === selected.color) return;
  rememberEdit(snapshotDrawing());
  selected.color = color;
  render();
  canvas.focus();
};

function savePng(transparent) {
  $('export-options').hidePopover();
  try {
    let source = canvas;
    if (transparent) {
      if (!exportCanvas) {
        const surface = document.createElement('canvas');
        renderExport = createRenderer(surface, limit);
        exportCanvas = surface;
      }
      exportCanvas.width = canvas.width;
      exportCanvas.height = canvas.height;
      renderExport(visibleShapes(), {...view, transparent:true});
      source = exportCanvas;
    }
    source.toBlob(blob => {
      if (!blob) { status('The browser could not export this frame.'); return; }
      download(blob, 'png', transparent ? 'contour-transparent' : undefined);
      status(transparent ? 'Transparent PNG exported.' : 'PNG exported.');
    },'image/png');
  } catch (error) {
    status(error.message);
  }
}

$('snapshot').onclick = () => savePng(false);
$('snapshot-transparent').onclick = () => savePng(true);

function unlockRecording() {
  clearInterval(liveCapture);
  liveCapture = null;
  recorder = null;
  recordingScript = false;
  $('record').textContent = 'Record video';
  $('stop-recording').hidden = true;
  $('play').disabled = $('seek').disabled = $('drawing').disabled = mode !== 'script';
  $('run').disabled = runningScript;
  $('select').disabled = $('draw').disabled = $('line').disabled = false;
  render();
}
$('record').onclick = $('stop-recording').onclick = () => {
  $('export-options').hidePopover();
  if (recorder) {
    if (recorder.state === 'recording') {
      if (recordingScript) pause();
      recorder.stop();
    }
    return;
  }
  let stream;
  try {
    if (!canvas.captureStream || typeof MediaRecorder === 'undefined') throw new Error('Video recording is unavailable in this browser.');
    const mimeType = ['video/mp4;codecs=avc1.420028','video/webm;codecs=vp9','video/webm;codecs=vp8','video/mp4','video/webm']
      .find(type => MediaRecorder.isTypeSupported(type));
    stream = canvas.captureStream(30);
    recorder = new MediaRecorder(stream, mimeType ? {mimeType,videoBitsPerSecond:8000000} : {videoBitsPerSecond:8000000});
    const chunks = [];
    let failed = false;
    recorder.ondataavailable = event => { if (event.data.size) chunks.push(event.data); };
    recorder.onerror = () => { failed = true; status('Video recording failed.'); };
    recorder.onstop = () => {
      const type = recorder.mimeType || chunks[0]?.type || 'video/webm';
      stream.getTracks().forEach(track => track.stop());
      if (recordingScript) pause();
      unlockRecording();
      if (failed || !chunks.length) { status('The browser could not export this recording.'); return; }
      download(new Blob(chunks,{type}), type.includes('mp4') ? 'mp4' : 'webm');
      status('Video exported.');
    };
    recordingScript = mode === 'script';
    if (recordingScript) {
      pause();
      time = 0;
      $('play').disabled = $('seek').disabled = $('drawing').disabled = true;
      $('select').disabled = $('draw').disabled = $('line').disabled = true;
    }
    $('run').disabled = true;
    recorder.start();
    $('record').textContent = 'Stop recording';
    $('stop-recording').hidden = false;
    status(recordingScript ? 'Recording choreography…' : 'Recording live drawing…');
    render();
    if (recordingScript) play();
    else liveCapture = setInterval(render, 1000 / 30);
  } catch (error) {
    stream?.getTracks().forEach(track => track.stop());
    unlockRecording();
    status(error.message);
  }
};

try {
  renderStage = createRenderer(canvas, limit);
  render();
} catch (error) {
  status(error.message);
  for (const id of ['run','export','record','snapshot','snapshot-transparent','select','draw','line','canvas-width','canvas-height','background-color','stroke-color','stroke-thickness','fluid-magnetism']) $(id).disabled = true;
}
