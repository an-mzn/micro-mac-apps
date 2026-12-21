'use strict';

const exampleName = 'Satellites';
const example = `// ${exampleName}, a ring study mapped from a 30 fps reference.
// Every circle stays fully opaque. Satellites emerge and recede through geometry.
const fps = 30;
const center = {x:360, y:450};
const restingRadius = 70.085;
const releaseRadius = 213.891;

const orbitStart = 44;
const orbitSettle = 78;
const slotAngle = 360/8;
const orbitSamplesPerFrame = 4;

// The existing orbit after the satellites have reached even spacing.
const settledOrbit = [
  [24.063,45.000,63.009,8], [25.138,45.001,63.012,8], [26.171,45.002,63.011,8], [27.172,45.000,63.020,8], [28.133,45.001,63.008,8],
  [29.055,44.999,63.009,8], [29.934,45.000,63.009,8], [30.770,45.000,63.010,8], [31.570,45.002,63.007,8], [32.341,45.001,63.005,8],
  [33.075,45.000,63.011,8], [33.772,45.001,63.004,8], [34.440,45.000,63.009,8], [35.084,44.999,63.011,8], [35.680,45.001,63.009,8],
  [36.263,45.000,63.008,8], [36.815,45.000,63.007,8], [37.339,45.000,63.009,8], [37.840,45.000,63.010,8], [38.308,45.001,63.010,8],
  [38.768,45.000,63.008,8], [39.191,45.002,63.010,8], [39.614,44.997,63.012,8], [39.994,45.001,63.008,8], [40.364,45.000,63.011,8],
  [40.709,45.002,63.012,8], [41.043,45.003,63.009,8], [41.366,45.001,63.019,8], [41.660,45.000,63.009,8], [41.942,45.000,63.008,8],
  [42.209,44.999,63.011,8], [42.462,44.999,63.007,8], [42.694,45.000,63.011,8], [42.923,45.000,63.009,8], [43.127,45.001,63.013,8],
  [43.322,45.001,63.016,8], [43.506,45.000,63.008,8], [43.681,44.999,63.010,8], [43.836,45.001,63.008,8], [43.987,44.997,63.009,8],
  [44.111,45.002,63.007,8], [44.237,45.001,63.010,8], [44.353,45.001,63.006,8], [44.459,44.998,63.011,8], [44.554,45.000,63.011,8],
  [44.643,44.997,63.012,8], [44.712,45.000,63.010,8], [44.770,45.001,63.011,8],
];
const orbitEnd = orbitSettle+settledOrbit.length;
const turnEaseFrames = 6;
const turnEaseStart = orbitEnd-turnEaseFrames;
const pauseFrames = 9;
const turnFrame = orbitEnd+pauseFrames;
const recollectionTime = 7.22;
const closingDuration = .68;
const beadClosingDuration = .36;
duration(recollectionTime+closingDuration+1/fps);

function returnTime(time) {
  const frame = time*fps;
  if (frame >= orbitStart) {
    const progress = (orbitEnd-frame)/(orbitEnd-orbitStart);
    return turnFrame/fps+(recollectionTime-turnFrame/fps)*progress;
  }
  const remaining = frame/orbitStart;
  // Give the gathered bead its fastest contraction at the moment of contact.
  const advance = .72*remaining*remaining;
  return recollectionTime+closingDuration*(1-remaining)*(1-advance);
}

function ringEase(progress) {
  const endSlope = 3*Math.exp(-3);
  return (Math.expm1(-3*progress)+endSlope*progress)/(Math.expm1(-3)+endSlope);
}

function withReturn(outbound) {
  const hold = {...outbound.at(-1), t:turnFrame/fps};
  const contactRadius = outbound.find(key => key.t === orbitStart/fps).r;
  const lastAligned = outbound.findLast(key => key.t < orbitStart/fps);
  const returnStackWeight = key => openingStackWeight(key.t < orbitStart/fps ? key.r : lastAligned.r);
  const reversal = outbound.slice(0,-1).reverse().map(key => {
    const t = returnTime(key.t);
    if (t <= recollectionTime) return key.orbit ? {...key, t, stackWeight:returnStackWeight(key)} : {...key, t};
    // Move the rim inward as the gathered satellites shrink.
    const u = Math.min(1,(t-recollectionTime)/closingDuration);
    const radius = releaseRadius+(restingRadius-releaseRadius)*ringEase(u);
    if (!key.orbit) return {...key, t, r:radius};
    const beadProgress = Math.min(1,(t-recollectionTime)/beadClosingDuration);
    // Match the incoming shrink rate at contact, then taper to zero on the rim.
    const shrink = ease(beadProgress)+beadClosingDuration*beadProgress*(1-beadProgress)**2;
    const r = contactRadius*(1-shrink);
    return {...key, t, orbit:{...key.orbit, radius, angle:0}, r, stackWeight:returnStackWeight(key), ...beadJoin(r)};
  });
  return [...outbound,hold,...reversal];
}

function settledWeight(frame) {
  return ease((frame-62)/18);
}

// A subpixel correction through the first separated arcs.
function spreadRimCorrection(frame) {
  return .44 * ease((frame-62)/2) * (1-ease((frame-64)/17));
}

const rimRadii = Array.from({length:orbitEnd+1}, (_,frame) => {
  if (frame <= orbitStart) return restingRadius+(releaseRadius-restingRadius)*ringEase(frame/orbitStart);
  return 214+.47*settledWeight(frame)+spreadRimCorrection(frame);
});
// Sample the contraction at the same times as the bead to keep it on the rim.
const ringKeys = rimRadii.flatMap((r,frame) => {
  if (frame >= orbitStart) return [{t:frame/fps, ...center, r}];
  return Array.from({length:orbitSamplesPerFrame}, (_,step) => {
    const sampleFrame = frame+step/orbitSamplesPerFrame;
    return {t:sampleFrame/fps, ...center, r:rimRadiusAt(sampleFrame)};
  });
});
circle("ring", withReturn(ringKeys));

function rimRadiusAt(frame) {
  const firstFrame = Math.floor(frame);
  const nextFrame = Math.ceil(frame);
  return rimRadii[firstFrame]+(rimRadii[nextFrame]-rimRadii[firstFrame])*(frame-firstFrame);
}

function onRim(degrees, frame) {
  return {orbit:{...center, radius:rimRadiusAt(frame), angle:degrees*Math.PI/180}};
}

function ease(value) {
  const u = Math.max(0,Math.min(1,value));
  return u*u*(3-2*u);
}

// Keep the smallest bead inside the rim stroke as it emerges or recedes.
function beadJoin(radius) {
  return {
    strokeScale:Math.min(1,radius/3),
    magneticWeight:ease(radius/8)
  };
}

function openingStackWeight(radius) {
  return ease((radius-30)/11.4);
}

function openingBead(frame) {
  const growthStart = .484*fps;
  const rim = rimRadiusAt(frame);
  // The bead emerges as the ring expands and folds back into it on return.
  const opening = ease((rim-134)/54);
  // Carry the bead's growth into distribution without easing to a stop first.
  const growth = Math.max(0,(frame-growthStart)/(orbitStart-growthStart));
  const radius = 22*opening+19.4*growth*growth;
  const releaseWeight = openingStackWeight(radius);
  const join = beadJoin(radius);
  // Keep the emergence from the stroke, then ease the aligned stack into
  // full magnetic strength as it approaches distribution.
  const blend = ease((radius-4)/14);
  const openingWeight = ease(radius/18)*(.4+.6*releaseWeight);
  const magneticWeight = join.magneticWeight+(openingWeight-join.magneticWeight)*blend;
  return {
    ...onRim(0,frame),
    r:radius, opacity:1, stackWeight:0, strokeScale:join.strokeScale, magneticWeight
  };
}

// The shared spacing curve is specified by its position and speed at a
// handful of points in the release. Tangents match between segments.
const spacingCurve = [
  [orbitStart,0,0], [50,.094,.0248], [56,.445,.0609],
  [62,.826,.0295], [69,.958,.0077], [orbitSettle,1,0]
];

function orbitalSpacing(frame) {
  const end = spacingCurve.findIndex(([time]) => time > frame);
  const [startFrame,start,enteringSpeed] = spacingCurve[end-1];
  const [endFrame,target,leavingSpeed] = spacingCurve[end];
  const length = endFrame-startFrame;
  const u = (frame-startFrame)/length;
  const v = 1-u;
  return start+ease(u)*(target-start)+length*u*v*(v*enteringSpeed-u*leavingSpeed);
}

function distribute(slot, frame) {
  const duration = orbitSettle-orbitStart;
  const time = (frame-orbitStart)/duration;
  const spread = orbitalSpacing(frame);
  const [targetHeading,,targetRadius] = settledOrbit[0];
  const nextHeading = settledOrbit[1][0];
  const targetSlope = (nextHeading-targetHeading)*duration;
  // Ease the shared heading from rest into the existing settled-orbit speed.
  const heading = time**3*(targetHeading+(3*targetHeading-targetSlope)*(1-time));
  const startRadius = openingBead(orbitStart).r;
  const radius = startRadius+(targetRadius-startRadius)*Math.sqrt(spread);
  const angle = heading+slot*slotAngle*spread;
  // Introduce stack pressure as the aligned outlines begin to separate.
  const stackWeight = openingStackWeight(openingBead(orbitStart-1/orbitSamplesPerFrame).r)
    * ease((frame-orbitStart)/4);
  return {...onRim(angle,frame), r:radius, opacity:1, stackWeight, magneticWeight:1};
}

function settledPose(slot, frame) {
  const u = Math.max(0,(frame-turnEaseStart)/turnEaseFrames);
  // Keep the incoming rate at the start of the turn and reduce it to
  // zero at twelve o'clock, where the mirrored track takes over.
  const sourceFrame = frame+turnEaseFrames*u*u*(1-u);
  const firstFrame = Math.floor(sourceFrame);
  const fraction = sourceFrame-firstFrame;
  const atTop = [slotAngle,slotAngle,63];
  const [heading,gap,radius] = settledOrbit[firstFrame-orbitSettle] ?? atTop;
  const [nextHeading,nextGap,nextRadius] = settledOrbit[firstFrame+1-orbitSettle] ?? atTop;
  const angle = heading+slot*gap+fraction*(nextHeading-heading+slot*(nextGap-gap));
  const r = radius+fraction*(nextRadius-radius)-.12*settledWeight(frame);
  return {...onRim(angle,frame),r,opacity:1,fill:0};
}

for (let slot=0; slot<8; slot++) {
  const keys = [];
  for (let frame=0; frame<=orbitEnd; frame++) {
    if (frame < orbitStart) {
      for (let step=0;step<orbitSamplesPerFrame;step++) {
        const sampleFrame = frame+step/orbitSamplesPerFrame;
        keys.push({t:sampleFrame/fps,...openingBead(sampleFrame)});
      }
      continue;
    }
    if (frame < orbitSettle) {
      for (let step=0;step<orbitSamplesPerFrame;step++) {
        const sampleFrame = frame+step/orbitSamplesPerFrame;
        keys.push({t:sampleFrame/fps,...distribute(slot,sampleFrame)});
      }
      continue;
    }
    const samples = frame>=turnEaseStart && frame<orbitEnd ? orbitSamplesPerFrame : 1;
    for (let step=0;step<samples;step++) {
      const sampleFrame = frame+step/samples;
      keys.push({t:sampleFrame/fps,...settledPose(slot,sampleFrame)});
    }
  }
  circle("satellite-" + (slot+1),withReturn(keys));
}
`;

function orbitPosition({x, y, radius, angle}) {
  return {x:x+Math.sin(angle)*radius, y:y-Math.cos(angle)*radius};
}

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
  if (a.orbit && b.orbit) {
    const start = a.orbit, end = b.orbit;
    const delta = end.angle-start.angle;
    const angle = start.angle + Math.atan2(Math.sin(delta),Math.cos(delta))*mix;
    Object.assign(result, orbitPosition({
      x:start.x+(end.x-start.x)*mix,
      y:start.y+(end.y-start.y)*mix,
      radius:start.radius+(end.radius-start.radius)*mix,
      angle
    }));
  }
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
    const fields = type === 'circle' ? ['x','y','r','opacity','fill','magneticWeight','strokeScale','stackWeight','holeScale'] : ['x','y','x2','y2','opacity'];
    let previous = {t:-1, opacity:1, color:null, fill:0, magneticWeight:1, strokeScale:1, stackWeight:1, holeScale:1};
    const frames = keys.map(key => {
      if (!key || typeof key !== 'object') throw new Error(id + ' has an invalid keyframe.');
      const frame = {...previous, ...key, t:key.t, ease:key.ease ?? 'linear'};
      if (!Number.isFinite(frame.t) || frame.t <= previous.t || frame.t < 0 || frame.t > data.seconds)
        throw new Error(id + ' needs strictly increasing times within the duration.');
      if (type==='circle' && frame.orbit != null) {
        const orbit = frame.orbit;
        if (!['x','y','radius','angle'].every(key => Number.isFinite(orbit[key]) && Math.abs(orbit[key]) <= 100000)
          || orbit.radius < 0) throw new Error(id + ' has an invalid orbit.');
        Object.assign(frame,orbitPosition(orbit));
      }
      if (!fields.every(field => Number.isFinite(frame[field]) && Math.abs(frame[field]) <= 100000)
        || frame.opacity < 0 || frame.opacity > 1 || (type === 'circle' && (frame.r < 0 || frame.fill < 0 || frame.fill > 1
          || frame.magneticWeight < 0 || frame.magneticWeight > 1 || frame.strokeScale < 0 || frame.strokeScale > 1
          || frame.stackWeight < 0 || frame.stackWeight > 1 || frame.holeScale < 0 || frame.holeScale > 1)))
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
