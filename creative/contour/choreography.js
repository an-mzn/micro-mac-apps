'use strict';

const example = `// Eight circles peel off one bead, spread clockwise, then gather anticlockwise.
duration(8.1);
const center = {x:360, y:450};
const ringRadius = 214;
const count = 8;
const pitch = 2 * Math.PI / count;
const launch = 1.56;
const spreadEnd = 2.90;
const settleEnd = 4.0;
const gatherStart = 5.74;
const gatherSettleEnd = 5.88;
const packedAt = 6.65;
const seedRadius = 41;
const satelliteRadius = 63;
const settleAngle = Math.PI / 10;

circle("ring", [
  {t:0, ...center, r:72},
  {t:.56, r:ringRadius, ease:"smooth"},
  {t:7.04, r:ringRadius},
  {t:8.1, r:72, ease:"smooth"}
]);

const mix = (a,b,t) => a+(b-a)*t;
const unit = t => Math.max(0, Math.min(1,t));
const smooth = t => { const u=unit(t); return u*u*(3-2*u); };
const onRim = angle => ({x:center.x+Math.sin(angle)*ringRadius, y:center.y-Math.cos(angle)*ringRadius});

// The moving part of the chain shares one angular displacement.
const launchShoulder = .32;
function separate(distance) {
  if (distance <= 0) return 0;
  if (distance >= launchShoulder) return distance-launchShoulder/2;
  const u = distance/launchShoulder;
  return launchShoulder*u*u*u*(1-u/2);
}

for (let slot=count; slot>=1; slot--) {
  const top = slot===1;
  const offset = pitch*(count-slot);
  function pose(u) {
    const total = pitch*count-settleAngle+launchShoulder/2;
    const spacing = mix(.7, 1, smooth((u-.32)/.64));
    const angle = separate(total*smooth(u)-offset*spacing);
    const size = mix(seedRadius,satelliteRadius,smooth(u/.38));
    return {...onRim(angle), r:size, opacity:top ? 1 : smooth(angle*ringRadius/seedRadius), fill:0};
  }
  const keys = [
    {t:.57, ...onRim(0), r:0, opacity:top ? 1 : 0, fill:1},
    {t:.68, r:26, ease:"smooth"},
    {t:.97, r:seedRadius, fill:0, ease:"smooth"},
    {t:launch, ...pose(0)}
  ];
  for (let i=1; i<=160; i++) {
    const u=i/160;
    keys.push({t:mix(launch,spreadEnd,u), ...pose(u)});
  }
  const target = pitch*slot;
  for (let i=1; i<=64; i++) {
    const u=i/64;
    keys.push({t:mix(spreadEnd,settleEnd,u),...onRim(target-settleAngle*(1-smooth(u)))});
  }
  keys.push({t:gatherStart});
  for (let i=1; i<=24; i++) {
    const u=i/24;
    keys.push({t:mix(gatherStart,gatherSettleEnd,u),...onRim(target-settleAngle*smooth(u))});
  }
  for (let i=1; i<=160; i++) {
    const u=i/160;
    keys.push({t:mix(gatherSettleEnd,packedAt,u), ...pose(1-u)});
  }
  keys.push({t:6.81, r:32, fill:0, ease:"smooth"});
  keys.push({t:6.98, r:13, fill:1, ease:"smooth"});
  keys.push({t:7.07, r:0, ease:"smooth"});
  circle("satellite-" + slot,keys);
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
    const fields = type === 'circle' ? ['x','y','r','opacity','fill'] : ['x','y','x2','y2','opacity'];
    let previous = {t:-1, opacity:1, color:null, fill:0};
    const frames = keys.map(key => {
      if (!key || typeof key !== 'object') throw new Error(id + ' has an invalid keyframe.');
      const frame = {...previous, ...key, t:key.t, ease:key.ease ?? 'linear'};
      if (!Number.isFinite(frame.t) || frame.t <= previous.t || frame.t < 0 || frame.t > data.seconds)
        throw new Error(id + ' needs strictly increasing times within the duration.');
      if (!fields.every(field => Number.isFinite(frame[field]) && Math.abs(frame[field]) <= 100000)
        || frame.opacity < 0 || frame.opacity > 1 || (type === 'circle' && (frame.r < 0 || frame.fill < 0 || frame.fill > 1)))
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
