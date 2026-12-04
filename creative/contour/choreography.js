'use strict';

const example = `// The small circles emerge at twelve o'clock and travel through the ring.
duration(8.1);
const center = {x:360, y:450};
const ringRadius = 214;
const top = {x:center.x, y:center.y-ringRadius};

circle("ring", [
  {t:0, ...center, r:0},
  {t:.86, r:ringRadius, ease:"smooth"},
  {t:7.48, r:ringRadius},
  {t:8.1, r:0, ease:"smooth"}
]);

const mix = (a, b, t) => a + (b-a)*t;
const easyEase = t => t*t*(3-2*t);

function travel(keys, start, duration, from, bend, to, startRadius, endRadius) {
  // Sample a curve with zero velocity at both ends of the move.
  const steps = 32;
  for (let step = 1; step <= steps; step++) {
    const progress = step / steps;
    const u = easyEase(progress);
    keys.push({
      t:start + duration * progress,
      x:mix(mix(from.x,bend.x,u), mix(bend.x,to.x,u), u),
      y:mix(mix(from.y,bend.y,u), mix(bend.y,to.y,u), u),
      r:mix(startRadius,endRadius,u)
    });
  }
}

for (let i = 0; i < 8; i++) {
  const angle = i * Math.PI / 4 - Math.PI / 2;
  const target = {
    x:center.x + Math.cos(angle)*ringRadius,
    y:center.y + Math.sin(angle)*ringRadius
  };
  const bend = {
    x:mix((top.x + target.x)/2, center.x, .34),
    y:mix((top.y + target.y)/2, center.y, .34)
  };
  const spawn = i === 0 ? .83 : 1.34 + (i-1)*.145;
  const depart = spawn + (i === 0 ? .58 : .16);
  const returnAt = 5.56 + (7-i)*.14;
  const returnDuration = .64;

  const keys = [
    {t:spawn, ...top, r:0},
    {t:depart, r:48, ease:"smooth"}
  ];
  travel(keys, depart, .7, top, bend, target, 48, 62);
  keys.push({t:returnAt});
  travel(keys, returnAt, returnDuration, target, bend, top, 62, 34);
  keys.push({t:returnAt + returnDuration + .24, r:0, ease:"smooth"});
  circle("satellite-" + i, keys);
}
`;

function sample(track, t) {
  const frames = track.frames;
  if (t < frames[0].t) return null;
  let low = 0, high = frames.length;
  while (high - low > 1) {
    const middle = (low + high) >> 1;
    if (frames[middle].t <= t) low = middle;
    else high = middle;
  }
  const a = frames[low], b = frames[high];
  if (!b || b.ease === 'hold') return {...a, type:track.type};
  let mix = (t - a.t) / (b.t - a.t);
  if (b.ease === 'smooth') mix = mix * mix * (3 - 2 * mix);
  const result = {type:track.type, color:a.color};
  for (const key of track.fields) result[key] = a[key] + (b[key] - a[key]) * mix;
  return result;
}

function validateChoreography(data, limit) {
  if (!Number.isFinite(data.seconds) || data.seconds <= 0 || data.seconds > 180)
    throw new Error('Set duration to a number between 0 and 180 seconds.');
  if (!data.tracks.length || data.tracks.length > limit) throw new Error('Use 1 to ' + limit + ' shapes.');
  const ids = new Set();
  const tracks = data.tracks.map(({id,type,keys}) => {
    if (typeof id !== 'string' || !id.trim() || ids.has(id)) throw new Error('Each shape needs a unique text ID.');
    ids.add(id);
    if (!Array.isArray(keys) || !keys.length || keys.length > 2000) throw new Error(id + ' needs 1 to 2000 keyframes.');
    const fields = type === 'circle' ? ['x','y','r','opacity'] : ['x','y','x2','y2','opacity'];
    let previous = {t:-1, opacity:1, color:null};
    const frames = keys.map(key => {
      if (!key || typeof key !== 'object') throw new Error(id + ' has an invalid keyframe.');
      const frame = {...previous, ...key, t:key.t, ease:key.ease ?? 'linear'};
      if (!Number.isFinite(frame.t) || frame.t <= previous.t || frame.t < 0 || frame.t > data.seconds)
        throw new Error(id + ' needs strictly increasing times within the duration.');
      if (!fields.every(field => Number.isFinite(frame[field]) && Math.abs(frame[field]) <= 100000)
        || frame.opacity < 0 || frame.opacity > 1 || (type === 'circle' && frame.r < 0))
        throw new Error(id + ' has invalid geometry or opacity.');
      if (frame.color !== null && (typeof frame.color !== 'string' || !/^#[0-9a-f]{6}$/i.test(frame.color)))
        throw new Error(id + ' needs a six-digit hex color or null.');
      if (!['linear','smooth','hold'].includes(frame.ease)) throw new Error(id + ' has an unknown easing.');
      previous = frame;
      return frame;
    });
    return {type, fields, frames};
  });
  return {tracks, seconds:data.seconds};
}

function compileChoreography(script, limit) {
  const source = 'const makeScene = (duration, circle, line) => {\n"use strict";\n' + script +
    '\n};\nlet seconds; const tracks = [];\ntry {\n' +
    'makeScene(value => { seconds = value; }, (id, keys) => tracks.push({id, keys, type:"circle"}), ' +
    '(id, keys) => tracks.push({id, keys, type:"line"}));\npostMessage({seconds, tracks});\n' +
    '} catch (error) { postMessage({error: error.message}); }';
  const url = URL.createObjectURL(new Blob([source], {type:'text/javascript'}));
  return new Promise((resolve, reject) => {
    let worker;
    let timer;
    function finish() {
      clearTimeout(timer);
      worker?.terminate();
      URL.revokeObjectURL(url);
    }
    try {
      worker = new Worker(url);
      worker.onmessage = ({data}) => {
        finish();
        try {
          if (data.error) throw new Error(data.error);
          resolve(validateChoreography(data, limit));
        } catch (error) {
          reject(error);
        }
      };
      worker.onerror = event => {
        event.preventDefault();
        finish();
        reject(new Error(event.message || 'The script could not run.'));
      };
      timer = setTimeout(() => {
        finish();
        reject(new Error('Script timed out. Check for an endless loop.'));
      }, 1500);
    } catch (error) {
      finish();
      reject(error);
    }
  });
}
