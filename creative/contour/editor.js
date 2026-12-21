'use strict';

const $ = id => document.getElementById(id);
const canvas = $('canvas');
const referenceWidth = 720;
const referenceHeight = 900;
const drawingPixelScale = canvas.width/referenceWidth;
const scriptPixelScale = 2;
const dimensionInputs = [$('canvas-width'), $('canvas-height')];
const view = {
  x:0, y:0, width:referenceWidth, height:referenceHeight, pixelScale:drawingPixelScale, inverted:false,
  background:$('background-color').value, stroke:$('stroke-color').value,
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
let selection = new Set();
let copiedShapes = [];
let gesture = null;
let playback = null;
let recorder = null;
let runningScript = false;
let recordingScript = false;
let referenceDemo = false;
let renderStage;
let renderExport;
let exportCanvas;
const status = message => { $('status').textContent = message; };
$('script').value = example;

function paletteColor(hex) {
  if (!view.inverted) return hex;
  const channels = Number.parseInt(hex.slice(1), 16) ^ 0xffffff;
  return '#' + channels.toString(16).padStart(6, '0');
}

function currentPalette() {
  if (mode !== 'script') return view;
  const palette = {...view, pixelScale:drawingPixelScale*scriptPixelScale};
  if (!referenceDemo) return palette;
  return {
    ...palette,
    stroke:view.stroke === '#f5f5ed' ? '#ffffff' : view.stroke,
    thickness:view.thickness === 1.7 ? 3 : view.thickness,
    feather:.85,
    magnetism:view.magnetism === 50 ? 35 : view.magnetism
  };
}

function visibleShapes() {
  if (mode === 'script') return tracks.map(track => sample(track, time)).filter(Boolean);
  return gesture?.drafts.length ? [...shapes, ...gesture.drafts] : shapes;
}

function overlayMark(tag, attributes, className) {
  const mark = document.createElementNS('http://www.w3.org/2000/svg', tag);
  mark.setAttribute('class', className);
  for (const [key, value] of Object.entries(attributes)) mark.setAttribute(key, value);
  return mark;
}

function render() {
  const scene = visibleShapes();
  const palette = currentPalette();
  const width = Math.round(view.width*palette.pixelScale);
  const height = Math.round(view.height*palette.pixelScale);
  const scriptResolution = $('script-resolution');
  const scriptWidth = Math.round(view.width*drawingPixelScale)*scriptPixelScale;
  const scriptHeight = Math.round(view.height*drawingPixelScale)*scriptPixelScale;
  const scriptSize = 'Script canvas: ' + scriptWidth + ' × ' + scriptHeight + ' px';
  if (scriptResolution.textContent !== scriptSize) scriptResolution.textContent = scriptSize;
  if (canvas.width !== width) canvas.width = width;
  if (canvas.height !== height) canvas.height = height;
  renderStage?.(scene, palette);
  if (recorder?.events && recorder.state === 'recording') {
    recorder.events.push({
      t:recorder.events.length ? (performance.now()-recorder.origin)/1000 : 0,
      scene:scene.map(shape => ({...shape})), palette:{...palette}
    });
  }
  canvas.classList.toggle('is-moving', !!gesture?.originals.length && !!gesture.dragged);
  const overlay = $('selection');
  overlay.replaceChildren();
  if (mode === 'drawing' && !recorder && !gesture?.drafts.length) {
    const offset = Math.max(5, view.thickness / 2 + 2);
    for (const shape of selection) {
      const geometry = shape.type === 'circle'
        ? {cx:shape.x, cy:shape.y, r:shape.r + offset}
        : {x1:shape.x, y1:shape.y, x2:shape.x2, y2:shape.y2};
      overlay.append(overlayMark(shape.type, geometry, 'selection-outline'));
    }
    if (gesture?.box) overlay.append(overlayMark('rect', gesture.box, 'selection-box'));
  }
  updateTimeline();
  const canEdit = mode === 'drawing' && !gesture;
  $('undo').disabled = !canEdit || !undoStack.length;
  $('redo').disabled = !canEdit || !redoStack.length;
  $('clear-canvas').disabled = !canEdit || !shapes.length;
  const selectedColor = $('selected-color');
  selectedColor.disabled = !canEdit || !selection.size;
  const color = paletteColor(canEdit ? selection.values().next().value?.color ?? view.stroke : view.stroke);
  if (selectedColor.value !== color) selectedColor.value = color;
  for (const [index, input] of dimensionInputs.entries()) {
    input.disabled = !!recorder || !!gesture;
    if (input !== document.activeElement) {
      input.value = index === 0 ? canvas.width : canvas.height;
      input.removeAttribute('aria-invalid');
    }
  }
}

function snapshotDrawing() {
  return {
    shapes:shapes.map(shape => ({...shape})),
    selectedIndexes:shapes.flatMap((shape, index) => selection.has(shape) ? [index] : [])
  };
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
  selection = new Set(previous.selectedIndexes.map(index => shapes[index]));
  $('menu').hidden = true;
  render();
  canvas.focus();
}

$('undo').onclick = () => restoreEdit(undoStack, redoStack);
$('redo').onclick = () => restoreEdit(redoStack, undoStack);
$('clear-canvas').onclick = () => {
  if (mode !== 'drawing' || gesture || !shapes.length) return;
  rememberEdit(snapshotDrawing());
  shapes = [];
  selection.clear();
  $('menu').hidden = true;
  render();
  canvas.focus();
};

function point(event) {
  const box = canvas.getBoundingClientRect();
  return {x:view.x + (event.clientX-box.left)*view.width/box.width, y:view.y + (event.clientY-box.top)*view.height/box.height};
}

function segmentDistance(shape, p) {
  const dx = shape.x2-shape.x, dy = shape.y2-shape.y;
  const along = Math.max(0, Math.min(1, ((p.x-shape.x)*dx+(p.y-shape.y)*dy) / (dx*dx+dy*dy || 1)));
  return Math.hypot(p.x-shape.x-along*dx, p.y-shape.y-along*dy);
}

function hit(p) {
  const tolerance = Math.max(view.thickness / 2, 7 * view.width / canvas.getBoundingClientRect().width);
  const front = [...shapes].reverse();
  return front.find(shape => (shape.type === 'line' ? segmentDistance(shape,p) :
    Math.abs(Math.hypot(p.x-shape.x,p.y-shape.y)-shape.r)) <= tolerance)
    ?? front.find(shape => shape.type === 'circle' && Math.hypot(p.x-shape.x,p.y-shape.y) <= shape.r);
}

function touchesSelectionBox(shape, box) {
  const padding = view.thickness / 2;
  const left = box.x - padding, right = box.x + box.width + padding;
  const top = box.y - padding, bottom = box.y + box.height + padding;

  if (shape.type === 'circle') {
    const nearX = Math.max(left - shape.x, 0, shape.x - right);
    const nearY = Math.max(top - shape.y, 0, shape.y - bottom);
    const farX = Math.max(Math.abs(shape.x - left), Math.abs(shape.x - right));
    const farY = Math.max(Math.abs(shape.y - top), Math.abs(shape.y - bottom));
    return Math.hypot(nearX, nearY) <= shape.r && Math.hypot(farX, farY) >= shape.r;
  }

  // Clip the line segment's parameter to the interval inside each axis of the box.
  let entry = 0, exit = 1;
  for (const [start, end, min, max] of [[shape.x, shape.x2, left, right], [shape.y, shape.y2, top, bottom]]) {
    const delta = end - start;
    if (!delta) {
      if (start < min || start > max) return false;
      continue;
    }
    const t1 = (min - start) / delta, t2 = (max - start) / delta;
    entry = Math.max(entry, Math.min(t1, t2));
    exit = Math.min(exit, Math.max(t1, t2));
  }
  return entry <= exit;
}

canvas.addEventListener('pointerdown', event => {
  if (event.button !== 0 || !event.isPrimary || mode !== 'drawing' || gesture) return;
  canvas.focus();
  $('menu').hidden = true;
  const start = point(event);
  const before = snapshotDrawing();
  const priorSelection = selection;
  const target = hit(start) ?? null;
  const selectTool = tool === 'select';
  if (selectTool && target && !selection.has(target)) {
    selection = new Set(event.shiftKey ? [...priorSelection, target] : [target]);
  }
  const originals = target && selection.has(target)
    ? shapes.filter(shape => selection.has(shape)).map(shape => ({shape, original:{...shape}}))
    : [];
  gesture = {
    start, before, priorSelection, target, originals, drafts:[],
    marquee:selectTool && !target, pointerId:event.pointerId,
    clientX:event.clientX, clientY:event.clientY
  };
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

function canAddShapes(count) {
  if (shapes.length + count <= limit) return true;
  status('The drawing holds up to ' + limit + ' shapes.');
  return false;
}

function constrainDrag(dx, dy) {
  const angle = Math.round(Math.atan2(dy, dx) / (Math.PI / 4));
  if (angle % 4 === 0) return [dx, 0];
  if (angle % 2 === 0) return [0, dy];
  const step = (Math.abs(dx) + Math.abs(dy)) / 2;
  return [Math.sign(dx) * step, Math.sign(dy) * step];
}

function snapMove(original, dx, dy, constrained) {
  const x = original.type === 'line' ? (original.x + original.x2) / 2 : original.x;
  const y = original.type === 'line' ? (original.y + original.y2) / 2 : original.y;
  const offsetX = view.x + view.width / 2 - x - dx;
  const offsetY = view.y + view.height / 2 - y - dy;
  const tolerance = 6 * view.width / canvas.getBoundingClientRect().width;
  const snapX = Math.abs(offsetX) <= tolerance && (!constrained || dx !== 0);
  const snapY = Math.abs(offsetY) <= tolerance && (!constrained || dy !== 0);

  if (constrained && dx && dy) {
    const slope = Math.sign(dy / dx);
    if (snapX && (!snapY || Math.abs(offsetX) <= Math.abs(offsetY))) {
      return [dx + offsetX, dy + offsetX * slope];
    }
    if (snapY) return [dx + offsetY * slope, dy + offsetY];
  }
  return [dx + (snapX ? offsetX : 0), dy + (snapY ? offsetY : 0)];
}

function updateGesture(event) {
  const distance = Math.hypot(event.clientX-gesture.clientX,event.clientY-gesture.clientY);
  if (!gesture.dragged && distance < 3) return;
  gesture.dragged = true;
  gesture.drafts = [];
  const {start, originals} = gesture;
  const p = point(event);
  let dx = p.x - start.x;
  let dy = p.y - start.y;

  if (gesture.marquee) {
    const box = {x:Math.min(p.x,start.x), y:Math.min(p.y,start.y), width:Math.abs(dx), height:Math.abs(dy)};
    const matches = shapes.filter(shape => touchesSelectionBox(shape, box));
    selection = new Set(event.shiftKey ? [...gesture.priorSelection, ...matches] : matches);
    gesture.box = box;
    return;
  }

  if (event.shiftKey && (originals.length || tool === 'line')) {
    [dx, dy] = constrainDrag(dx, dy);
  }

  if (originals.length) {
    const {original} = originals.find(({shape}) => shape === gesture.target);
    [dx, dy] = snapMove(original, dx, dy, event.shiftKey);
    if (event.altKey) {
      for (const {shape, original} of originals) Object.assign(shape, original);
      if (distance >= 3 && canAddShapes(originals.length)) {
        gesture.drafts = originals.map(({original}) => translateShape(original, dx, dy));
      }
    } else {
      for (const {shape, original} of originals) Object.assign(shape, translateShape(original, dx, dy));
    }
  } else if (distance >= 3 && canAddShapes(1)) {
    const draft = tool === 'circle'
      ? {type:tool, ...start, opacity:1, r:Math.hypot(dx,dy)}
      : {type:tool, ...start, opacity:1, x2:start.x+dx, y2:start.y+dy};
    gesture.drafts.push(draft);
  }
}

canvas.addEventListener('pointermove', event => {
  if (gesture?.pointerId !== event.pointerId) return;
  updateGesture(event);
  render();
});
canvas.addEventListener('pointerup', event => {
  if (gesture?.pointerId !== event.pointerId) return;
  updateGesture(event);
  const {drafts, originals, before, dragged, target, priorSelection} = gesture;
  if (drafts.length || originals.some(({shape, original}) => shape.x !== original.x || shape.y !== original.y)) {
    rememberEdit(before);
  }
  if (drafts.length) {
    shapes.push(...drafts);
    selection = new Set(originals.length ? drafts : []);
  } else if (!dragged) {
    if (tool === 'select' && event.shiftKey) {
      selection = new Set(priorSelection);
      if (target) {
        if (selection.has(target)) selection.delete(target);
        else selection.add(target);
      }
    } else {
      selection = new Set(target ? [target] : []);
    }
  }
  gesture = null;
  render();
});
function cancelGesture() {
  if (!gesture) return;
  for (const {shape, original} of gesture.originals) Object.assign(shape, original);
  selection = gesture.priorSelection;
  gesture = null;
  render();
}
for (const eventType of ['pointercancel','lostpointercapture']) {
  canvas.addEventListener(eventType, event => {
    if (gesture?.pointerId === event.pointerId) cancelGesture();
  });
}

function removeSelected() {
  if (!selection.size || gesture || mode !== 'drawing') return;
  rememberEdit(snapshotDrawing());
  shapes = shapes.filter(shape => !selection.has(shape));
  selection.clear();
  $('menu').hidden = true;
  render();
  canvas.focus();
}
canvas.addEventListener('contextmenu', event => {
  if (mode !== 'drawing' || gesture) return;
  event.preventDefault();
  const target = hit(point(event));
  if (target && !selection.has(target)) selection = new Set([target]);
  render();
  if (!selection.size) return;
  const menu = $('menu');
  menu.hidden = false;
  menu.style.left = Math.max(0, Math.min(event.clientX, innerWidth-menu.offsetWidth))+'px';
  menu.style.top = Math.max(0, Math.min(event.clientY, innerHeight-menu.offsetHeight))+'px';
  menu.focus();
});
document.addEventListener('pointerdown', event => {
  if (event.target !== $('menu')) $('menu').hidden = true;
});
const arrowDirections = {
  ArrowLeft: [-1, 0],
  ArrowRight: [1, 0],
  ArrowUp: [0, -1],
  ArrowDown: [0, 1]
};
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
    if (key === 'c' && selection.size && !window.getSelection()?.toString()) {
      event.preventDefault();
      copiedShapes = shapes.filter(shape => selection.has(shape)).map(shape => ({...shape}));
      status(copiedShapes.length === 1 ? 'Shape copied.' : copiedShapes.length + ' shapes copied.');
      return;
    }
    if (key === 'v' && copiedShapes.length) {
      event.preventDefault();
      if (!event.repeat && canAddShapes(copiedShapes.length)) {
        rememberEdit(snapshotDrawing());
        const pasted = copiedShapes.map(shape => translateShape(shape, 16, 16));
        shapes.push(...pasted);
        selection = new Set(pasted);
        copiedShapes = pasted.map(shape => ({...shape}));
        render();
        canvas.focus();
      }
      return;
    }
  }

  if (event.metaKey || event.ctrlKey || event.altKey) return;
  if (Object.hasOwn(arrowDirections, event.key) && selection.size && mode === 'drawing' &&
      !gesture && $('menu').hidden) {
    event.preventDefault();
    const [x, y] = arrowDirections[event.key];
    const step = event.shiftKey ? 10 : 1;
    rememberEdit(snapshotDrawing());
    for (const shape of selection) Object.assign(shape, translateShape(shape, x * step, y * step));
    render();
    return;
  }

  if (event.key === 'Escape') {
    if (!$('menu').hidden) {
      $('menu').hidden = true;
      canvas.focus();
    } else if (gesture) {
      cancelGesture();
    } else if (selection.size && mode === 'drawing') {
      selection.clear();
      render();
    }
  } else if (['Backspace','Delete'].includes(event.key) && selection.size && mode === 'drawing') {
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
  const script = $('script').value;
  compileChoreography(script, limit).then(result => {
    if (recorder) return;
    if (gesture) cancelGesture();
    pause();
    ({tracks,seconds} = result);
    referenceDemo = script === example;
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

function updateTimeline() {
  $('seek').value = time;
  $('time').textContent = time.toFixed(2) + ' / ' + seconds.toFixed(2) + ' s';
}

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
    renderStage(visibleShapes(), currentPalette());
    updateTimeline();
    if (!loop && elapsed >= seconds) {
      pause();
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
  if (recorder || gesture || (view.width === width && view.height === height)) return;
  view.width = width;
  view.height = height;
  view.x = (referenceWidth - width) / 2;
  view.y = (referenceHeight - height) / 2;
  $('selection').setAttribute('viewBox', [view.x, view.y, width, height].join(' '));
  canvas.parentElement.style.setProperty('--ratio', width / height);
  render();
}

for (const [index, input] of dimensionInputs.entries()) {
  input.addEventListener('focus', () => input.select());
  input.addEventListener('input', () => {
    const scale = mode === 'script' ? scriptPixelScale : 1;
    const value = Number(input.value) / scale;
    const valid = /^\d{2,4}$/.test(input.value) && Number.isInteger(value) && value >= 64 && value <= 2160;
    if (!valid) {
      input.setAttribute('aria-invalid', 'true');
      return;
    }
    input.removeAttribute('aria-invalid');
    if (index === 0) resizeCanvas(value/drawingPixelScale, view.height);
    else resizeCanvas(view.width, value/drawingPixelScale);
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
const paletteFields = [['background-color','background'], ['stroke-color','stroke']];
$('invert-colors').onclick = () => {
  view.inverted = !view.inverted;
  $('invert-colors').setAttribute('aria-pressed', String(view.inverted));
  for (const [id, field] of paletteFields) $(id).value = paletteColor(view[field]);
  render();
};
for (const [id, field] of paletteFields) {
  $(id).oninput = () => {
    view[field] = paletteColor($(id).value);
    render();
  };
}
$('selected-color').onchange = () => {
  if (mode !== 'drawing' || !selection.size || gesture) return;
  const color = paletteColor($('selected-color').value);
  if ([...selection].every(shape => shape.color === color)) return;
  rememberEdit(snapshotDrawing());
  for (const shape of selection) shape.color = color;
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
      renderExport(visibleShapes(), {...currentPalette(), transparent:true});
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

async function finishRecording(session, duration) {
  session.state = 'encoding';
  $('record').textContent = 'Cancel export';
  $('stop-recording').ariaLabel = 'Cancel export';
  $('stop-recording').title = 'Cancel export';
  status('Preparing video export…');
  const surface = document.createElement('canvas');
  try {
    surface.width = canvas.width;
    surface.height = canvas.height;
    const paintFrame = createRenderer(surface, limit);
    let eventIndex = 0;
    const {blob,extension} = await encodeContourVideo({
      surface, fps:session.fps, duration, signal:session.controller.signal,
      paint(t) {
        if (!session.events) {
          paintFrame(session.tracks.map(track => sample(track,t)).filter(Boolean), session.palette);
          return;
        }
        while (eventIndex+1 < session.events.length && session.events[eventIndex+1].t <= t) eventIndex++;
        const {scene,palette} = session.events[eventIndex];
        paintFrame(scene,palette);
      },
      progress(frame,count) { status('Encoding video · ' + Math.floor(100*frame/count) + '%'); }
    });
    download(blob,extension);
    status('Video exported.');
  } catch (error) {
    status(session.controller.signal.aborted ? 'Export cancelled.' : error.message);
  } finally {
    surface.getContext('webgl2')?.getExtension('WEBGL_lose_context')?.loseContext();
    recorder = null;
    recordingScript = false;
    $('record').textContent = 'Record video';
    $('stop-recording').hidden = true;
    $('stop-recording').ariaLabel = 'Stop recording';
    $('stop-recording').title = 'Stop recording';
    $('play').disabled = $('seek').disabled = $('drawing').disabled = mode !== 'script';
    $('run').disabled = runningScript;
    $('select').disabled = $('draw').disabled = $('line').disabled = false;
    $('video-fps').disabled = false;
    render();
  }
}

$('record').onclick = $('stop-recording').onclick = () => {
  $('export-options').hidePopover();
  if (recorder) {
    if (recorder.state === 'encoding') recorder.controller.abort();
    else finishRecording(recorder, (performance.now()-recorder.origin)/1000);
    return;
  }
  if (!window.VideoEncoder || typeof ContourVideo === 'undefined') {
    status('Fixed-rate video export is unavailable in this browser.');
    return;
  }
  recordingScript = mode === 'script';
  const session = {
    state:'recording', fps:Number($('video-fps').value), controller:new AbortController(),
    origin:performance.now(), events:recordingScript ? null : [],
    tracks, palette:{...currentPalette()}
  };
  recorder = session;
  $('run').disabled = $('video-fps').disabled = true;
  $('stop-recording').hidden = false;
  if (recordingScript) {
    pause();
    $('play').disabled = $('seek').disabled = $('drawing').disabled = true;
    $('select').disabled = $('draw').disabled = $('line').disabled = true;
    finishRecording(session,seconds);
  } else {
    $('record').textContent = 'Stop recording';
    status('Recording live drawing…');
  }
  render();
};

try {
  renderStage = createRenderer(canvas, limit);
  render();
} catch (error) {
  status(error.message);
  for (const id of ['run','export','record','snapshot','snapshot-transparent','select','draw','line','canvas-width','canvas-height','invert-colors','background-color','stroke-color','stroke-thickness','fluid-magnetism']) $(id).disabled = true;
}
