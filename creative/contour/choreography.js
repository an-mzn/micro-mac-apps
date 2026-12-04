'use strict';

const example = `// Eight small circles grow together at twelve o'clock, then spread clockwise.
duration(8.1);
const center = {x:360, y:450};
const ringRadius = 214;
const fullTurn = 2 * Math.PI;
const pitch = fullTurn / 8;
const firstDeparture = 1.56;
const departureGap = .06;
const rampTime = .076;
const cruiseSpeed = pitch / .084;
const departures = Array.from({length:8}, (_,i) => firstDeparture+i*departureGap);
const arrivals = departures.slice(0,7).map((departure,i) => departure+(7-i)*pitch/cruiseSpeed+rampTime);
const arrival = Math.max(...arrivals);
const seedRadius = 40;
const satelliteRadius = 62;

circle("ring", [
  {t:0, ...center, r:0},
  {t:.54, r:ringRadius, ease:"smooth"},
  {t:7.48, r:ringRadius},
  {t:8.1, r:0, ease:"smooth"}
]);

const mix = (a, b, t) => a + (b-a)*t;
const easyEase = t => t*t*(3-2*t);
const onRim = angle => ({
  x:center.x + Math.sin(angle)*ringRadius,
  y:center.y - Math.cos(angle)*ringRadius
});

// Integrate the smooth velocity ramp so each circle reaches the same cruising speed.
function rampDistance(seconds) {
  const u = seconds / rampTime;
  return cruiseSpeed * rampTime * u*u*u*(1-u/2);
}

function angleTraveled(seconds, target) {
  const travelTime = target / cruiseSpeed + rampTime;
  if (seconds <= 0 || target === 0) return 0;
  if (seconds >= travelTime) return target;
  if (seconds < rampTime) return rampDistance(seconds);
  if (seconds > travelTime-rampTime) return target-rampDistance(travelTime-seconds);
  return cruiseSpeed * (seconds-rampTime/2);
}

// Include every departure on the shared clock so motion starts on its exact beat.
const spreadTimes = [...new Set([
  ...departures.slice(1),
  ...arrivals,
  ...Array.from({length:127}, (_,i) => mix(firstDeparture,arrival,(i+1)/128)),
  arrival
])].sort((a,b) => a-b);

for (let slot = 7; slot >= 0; slot--) {
  const target = pitch * slot;
  const depart = departures[7-slot];
  const stackedOpacity = slot === 0 ? 1 : 0;
  const keys = [
    {t:.64, ...onRim(0), r:0, opacity:stackedOpacity},
    {t:.94, r:seedRadius, ease:"smooth"},
    {t:firstDeparture, r:seedRadius}
  ];

  // The top outline represents the stack until the other outlines separate.
  for (const t of spreadTimes) {
    const angle = t === arrival ? target : angleTraveled(t-depart,target);
    const growth = easyEase(Math.min(1,(t-firstDeparture)/.32));
    const opacity = slot === 0 ? 1 : easyEase(Math.min(1,angle*ringRadius/seedRadius));
    keys.push({t, ...onRim(angle), r:mix(seedRadius,satelliteRadius,growth), opacity});
  }

  if (slot === 0) {
    keys.push({t:7.12}, {t:7.47, r:0, ease:"smooth"});
  } else {
    const returnAt = 5.35 + (slot-1)*.118;
    const returnDuration = .52 + (8-slot)*.11;
    keys.push({t:returnAt});
    for (let step = 1; step <= 96; step++) {
      const progress = step/96;
      const u = easyEase(progress);
      keys.push({
        t:returnAt+returnDuration*progress,
        ...onRim(mix(target,fullTurn,u)),
        r:mix(satelliteRadius,34,u)
      });
    }
    keys.push({t:returnAt+returnDuration+.24, r:0, ease:"smooth"});
  }
  circle("satellite-" + slot, keys);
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
