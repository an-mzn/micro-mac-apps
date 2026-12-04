'use strict';

const example = `// Eight small circles grow together at twelve o'clock, spread clockwise, and retrace their paths home.
duration(8.1);
const center = {x:360, y:450};
const ringRadius = 214;
const count = 8;
const pitch = 2 * Math.PI / count;
const firstDeparture = 1.56;
const departureGap = .11;
const spreadDuration = 1.34;
const easeIn = .36;
const easeOut = .42;
const cruiseSpeed = 2*Math.PI / (spreadDuration-(easeIn+easeOut)/2);

function motionFor(target) {
  // Short routes use shorter ramps so every circle can reach the same peak speed.
  const scale = Math.min(1, 1.8*target/(cruiseSpeed*(easeIn+easeOut)));
  const accelerate = easeIn*scale;
  const brake = easeOut*scale;
  const duration = target/cruiseSpeed+(accelerate+brake)/2;
  return {target, accelerate, brake, duration};
}

const motions = Array.from({length:count}, (_,i) => motionFor((count-i)*pitch));
const departures = motions.map((_,i) => firstDeparture+i*departureGap);
const arrivals = departures.map((departure,i) => departure+motions[i].duration);
const arrival = Math.max(...arrivals);
const gatherStart = 5.5;
const packedAt = gatherStart + (arrival-firstDeparture);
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

// Integrate smoothstep velocity for a gradual launch and a softer, longer landing.
function rampDistance(seconds, ramp) {
  const u = seconds/ramp;
  return cruiseSpeed*ramp*u*u*u*(1-u/2);
}

function angleTraveled(seconds, {target, accelerate, brake, duration}) {
  if (seconds <= 0) return 0;
  if (seconds >= duration) return target;
  if (seconds < accelerate) return rampDistance(seconds,accelerate);
  if (seconds > duration-brake) return target-rampDistance(duration-seconds,brake);
  return cruiseSpeed*(seconds-accelerate/2);
}

// Include every departure on the shared clock so motion starts on its exact beat.
const spreadTimes = [...new Set([
  ...departures.slice(1),
  ...arrivals,
  ...Array.from({length:127}, (_,i) => mix(firstDeparture,arrival,(i+1)/128)),
  arrival
])].sort((a,b) => a-b);

for (let slot = count; slot >= 1; slot--) {
  // The first circle takes a full lap. The last travels one eighth of a turn.
  const motion = motions[count-slot];
  const depart = departures[count-slot];
  const stackedOpacity = slot === 1 ? 1 : 0;
  const departurePose = {t:firstDeparture, ...onRim(0), r:seedRadius, opacity:stackedOpacity};
  const spread = [departurePose];

  for (const t of spreadTimes) {
    const angle = angleTraveled(t-depart,motion);
    const growth = easyEase(Math.min(1,(t-firstDeparture)/.46));
    // The last circle to leave supplies the visible outline for the initial stack.
    const opacity = slot === 1 ? 1 : easyEase(Math.min(1, angle*ringRadius/seedRadius));
    spread.push({t, ...onRim(angle), r:mix(seedRadius,satelliteRadius,growth), opacity});
  }

  // Reverse the same poses and intervals so the circles pack up anticlockwise.
  const gather = [...spread].reverse().map(frame => ({...frame, t:gatherStart+(arrival-frame.t)}));
  circle("satellite-" + slot, [
    {t:.64, ...onRim(0), r:0, opacity:stackedOpacity},
    {t:.94, r:seedRadius, ease:"smooth"},
    ...spread,
    ...gather,
    {t:packedAt+.26},
    {t:packedAt+.56, r:0, ease:"smooth"}
  ]);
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
