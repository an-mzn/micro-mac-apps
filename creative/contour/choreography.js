'use strict';

const example = `// Contour's ring study, mapped from a 30 fps reference.
duration(8.1);
const fps = 30;
const center = {x:360, y:450};
const ringRadii = [
  70.085, 71.02, 74.188, 80.131, 89.323, 101.731, 116.363, 131.476, 145.592, 158.0, 168.62, 177.565,
  185.047, 191.285, 196.465, 200.733, 204.209, 206.997, 209.181, 210.824, 211.985, 212.727, 213.082, 213.106,
  213.123, 213.123, 213.124, 213.124, 213.124, 213.124, 213.123, 213.124, 213.124, 213.124, 213.124, 213.124,
  213.124, 213.124, 213.233, 213.343, 213.452, 213.562, 213.672, 213.781, 213.891, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0,
  214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 214.0, 213.853, 213.707,
  213.31, 213.247, 212.951, 211.354, 207.821, 201.916, 193.341, 182.16, 169.114, 155.462, 142.384, 130.557,
  120.203, 111.27, 103.645, 97.139, 91.634, 86.982, 83.058, 79.803, 77.121, 74.947, 73.227, 71.922,
  71.002, 70.398, 70.119,
];

// Each row is [first visible angle, angular spacing, satellite radius, visible count].
// Angles and radii come from fitted outer arcs. The first fused frames are inferred.
const spread = [
  [0.5,0,43,1], [1,0,44,1], [2,0,44,1], [1,7.5,45,2], [0,9,46,3],
  [0,10.5,47,3], [0.0,12.0,50.0,4], [0.2,15.1,51.0,5], [0.4,18.15,53.0,5], [0.9,21.07,54.0,6],
  [1.0,24.0,56.0,6], [1.5,26.5,57.0,6], [2.04,28.82,58.0,7], [2.54,30.89,59.0,7], [3.04,32.82,59.0,7],
  [3.7,34.48,60.0,7], [4.5,36.0,61.0,8], [5.37,37.32,61.0,8], [6.21,38.51,62.0,8], [7.0,39.59,62.0,8],
  [8.21,40.46,62.0,8], [9.42,41.26,62.5,8], [10.5,42.0,63.0,8], [11.71,42.64,63.0,8], [12.87,43.18,63.0,8],
  [14.08,43.62,63.0,8], [15.58,43.96,63.0,8], [16.71,44.3,63.0,8], [18.0,44.55,63.0,8], [19.33,44.73,63.0,8],
  [20.46,44.89,63.5,8], [21.5,45.0,63.5,8], [23.0,45.0,63.5,8], [24.0,45.0,63.5,8], [25.12,45.02,63.5,8],
  [26.12,45.02,63.0,8], [27.12,45.02,63.0,8], [28.04,45.02,63.0,8], [29.0,45.0,63.0,8], [29.62,45.07,63.0,8],
  [30.58,45.05,63.0,8], [31.54,45.01,63.0,8], [32.21,45.03,63.0,8], [33.04,45.01,63.0,8], [33.58,45.05,63.0,8],
  [34.5,45.0,63.0,8], [35.04,45.01,63.5,8], [35.62,45.02,63.0,8], [36.08,45.05,63.0,8], [36.71,45.03,63.0,8],
  [37.21,45.03,63.0,8], [37.71,45.03,63.0,8], [38.21,45.03,63.0,8], [38.58,45.05,63.0,8], [39.12,45.02,63.0,8],
  [39.54,45.01,63.0,8], [40.0,45.0,63.0,8], [40.12,45.07,63.0,8], [40.62,45.02,63.0,8], [41.0,45.0,63.0,8],
  [41.21,45.03,63.0,8], [41.62,45.02,63.0,8], [42.0,45.0,63.0,8], [42.12,45.02,63.0,8], [42.5,45.0,63.0,8],
  [42.62,45.02,63.0,8], [42.79,45.04,63.0,8], [43.12,45.0,63.0,8], [43.21,45.03,63.0,8], [43.5,45.0,63.0,8],
  [43.62,45.02,63.0,8], [43.71,45.03,63.0,8], [44.0,45.0,63.0,8], [44.12,45.0,63.0,8], [44.12,45.02,63.0,8],
  [44.12,45.07,63.0,8], [44.5,45.0,63.0,8], [44.54,45.01,63.0,8], [44.62,45.0,63.0,8], [44.62,45.02,63.0,8],
  [44.71,45.03,63.0,8],
];
// Early peel-off fits [first angle, spacing, satellite radius].
const peelFit = [
  [2.53,4.65,43.71], [-2,9,35],
  [-2.39,12.12,39.05], [1.04,11.54,51.11],
  [.41,14.98,49.46], [.41,18.15,49.96],
  [.9,21.07,53], [.94,24.07,54.15],
  [1.86,26.51,56.53], [2.02,28.87,57.35]
];
// The occluded peel-off arcs vary in size as they join the next visible lobe.
const peelOutlines = [
  [[1.965,47.295],[4.568,30.554],[6.919,46.913]],
  [[0.606,44.035],[11.01,44.898],[16.653,30.301]],
  [[-2.265,38.21],[8.537,48.801],[20.726,39.972]],
  [[0.464,49.682],[12.782,51.085],[24.009,51.032],[36.333,48.782]],
  [[0.003,49.521],[15.741,50.91],[29.059,44.444],[31.822,45.993],[45.494,50.551],[60.866,50.147]],
  [[0.371,51.804],[18.864,51.71],[18.943,39.446],[36.8,51.104],[55.038,39.404],[55.084,51.676],[73.579,51.573]],
  [[0.826,53.379],[22.109,53.405],[43.121,52.308],[64.387,53.189],[85.666,53.739],[107.195,51.846]]
];
const gather = [
  [45.0,45.0,63.0,8], [45.08,44.96,63.0,8], [44.62,44.77,63.0,8], [44.33,44.21,63.0,8], [43.71,43.37,62.0,8],
  [42.71,42.14,61.0,8], [41.5,40.5,60.0,7], [40.0,38.36,59.0,7], [38.0,35.86,57.0,7], [36.0,33.0,55.0,6],
  [33.2,30.05,53.0,5], [30.5,27.0,52.0,5], [28.1,23.85,51.0,4], [25.5,21.0,49.5,4], [23.0,18.5,48.0,4],
  [20.42,16.25,47.0,3], [18.5,14.0,46.0,3], [16.08,12.25,45.0,3], [14.5,10.5,45.0,3], [15.0,0.0,44.0,1],
  [12.83,0.0,44.0,1], [10.67,0.0,43.0,1], [9.5,0.0,43.0,1], [8.62,0.0,43.0,1], [7.75,0.0,42.0,1],
  [6.88,0.0,43.0,1], [6.0,0.0,43.0,1], [5.16,0.0,43.0,1], [4.32,0.0,42.0,1], [3.48,0.0,42.0,1],
  [2.64,0.0,42.0,1], [1.8,0.0,42.0,1], [1.37,0.0,41.0,1], [0.93,0.0,40.0,1], [0.5,0.0,37.0,1],
];

// Blend the measured ring correction in during settling and out during collection.
function settledWeight(frame) {
  return ease((frame-62)/18)*(1-ease((frame-172)/12));
}

const rimRadii = ringRadii.map((radius, frame) => radius+.47*settledWeight(frame));
circle("ring", rimRadii.map((r,frame) => ({t:frame/fps, ...center, r})));

// Fitted occluded outlines during collection. Each row holds the angular offset,
// outline radius, and opacity. The trailing outline is absorbed
// before a second outline forms the compact collar around the returning bead.
const trailingOverlap = [
  [26,41,.29], [15.95,34.13,1]
];
// Fitted outlines for the final contraction into the collar, indexed by track.
const collectionFit = [
  {0:[18.75,46.303], 1:[31.88,42.107], 2:[46.61,45.586], 7:[33.928,29.689]},
  {0:[15.383,43.357], 1:[28.552,36.608], 2:[41.167,44.514]},
  {0:[15.413,46.7], 1:[25.046,34.236], 2:[35.242,44.854]},
  {0:[15.062,47], 1:[17.645,30.241], 6:[19.903,46.489]},
  {0:[13.458,44.825], 1:[15.105,44.535], 6:[16.75,44.481]}
];
const closingCollar = [
  [4,44,1], [4,44,1], [3.65,42.9,1],
  [3.5,42.6,1], [3,41.7,1], [2,40.4,1], [.55,38.6,1],
  [0,37.6,.95], [0,35,.9], [0,34,0]
];

// Radius corrections measured through the last two-pocket bead and its release.
const closingSizeFit = [-1,-1,-1,0,0,0,1,-1,-1,-1,-1,-1,-2,-2];

function onRim(degrees, frame) {
  return {orbit:{...center, radius:rimRadii[frame], angle:degrees*Math.PI/180}};
}

function ease(value) {
  const u = Math.max(0,Math.min(1,value));
  return u*u*(3-2*u);
}

// Geometry corrections inferred from the bead silhouette at frames 17–38.
const openingFit = [
  -4.8, .4, -4.3, -5.2, -5.1,
  -5.1, -5.2, -5.4, 2.6, 1.2,
  -.6, -1.5, -2.4, -3.1, -4.2,
  -4.2, -3.9, -3.2, -2.6, -2.4,
  -2.3, -2.1, -2, -1.4, -.8,
  -.4, -.7, -.6
];

function staggeredBead(slot, frame) {
  const elapsed = frame/30-.484-slot*.003;
  const align = (1-.88*ease((frame-24)/5))*(1-ease((frame-36)/5));
  const xOffset = (slot%4-1.5)*.6*align;
  const radiusDelta = openingFit[frame-17] ?? 0;
  const radius = Math.max(0,27*ease(elapsed/.16)+15*ease((elapsed-.16)/.42)+radiusDelta);
  return {
    ...onRim(Math.asin(xOffset/rimRadii[frame])*180/Math.PI,frame),
    r:radius, opacity:1, fill:0
  };
}

function arrangement(frame) {
  if (frame < 45) return [0,0,0,0,0];
  if (frame < 45+spread.length) return [...spread[frame-45],0];
  if (frame < 172) return [45,45,63,8,0];
  if (frame < 172+gather.length) return [...gather[frame-172],0];
  if (frame <= 212) return [0,0,[31,25,20,14,10,0][frame-207],1,1];
  return [0,0,0,0,0];
}

for (let slot=0; slot<8; slot++) {
  const keys = [];
  for (let frame=0; frame<ringRadii.length; frame++) {
    if (frame < 45) {
      keys.push({t:frame/fps,...staggeredBead(slot,frame)});
      continue;
    }
    if (frame < 48) {
      // The entire stack starts together, with a small range of clockwise
      // speeds while the outlines still read as one bead.
      const elapsed = frame-44;
      const speed = .49+slot*.022;
      const angle = elapsed*speed;
      keys.push({t:frame/fps,...onRim(angle,frame),r:43,opacity:1,fill:0});
      continue;
    }
    const [first,gap,r,count,fill] = arrangement(frame);
    if (frame < 63) {
      // The unreleased circles share the trailing contour. Begin each move
      // from there rather than holding a second, offset stack.
      const [start,spacing,radius] = peelFit[frame-48] ?? [first,gap,r];
      const outlines = peelOutlines[frame-48];
      const released = outlines?.length ?? count;
      const index = Math.max(0, slot - (8 - released));
      const [angle, outlineRadius] = outlines?.[index]
        ?? [start+index*spacing,radius];
      keys.push({t:frame/fps,...onRim(angle,frame),r:outlineRadius,opacity:1,fill:0});
      continue;
    }
    const visible = slot<count;
    // The hidden arcs share the stack. On reveal, start the blend at the
    // measured position so a new circle does not streak across the frame.
    let angle = first+slot*gap;
    if (!visible) {
      const [nextFirst,nextGap,,nextCount] = arrangement(frame+1);
      if (slot<nextCount) angle=nextFirst+slot*nextGap;
      else if (keys.length && keys.at(-1).opacity) {
        const previous=arrangement(frame-1);
        angle=Math.max(first+Math.max(0,count-1)*gap, previous[0]+slot*previous[1]-12);
      } else angle=0;
    }
    let opacity = visible ? 1 : 0;
    const settled = settledWeight(frame);
    let outlineRadius = r-.12*settled;
    const overlap = slot===7 ? trailingOverlap[frame-187]
      : slot===6 ? closingCollar[frame-191] : null;
    if (overlap) {
      const [offset, radius, strength] = overlap;
      angle = first+offset;
      outlineRadius = radius;
      opacity = strength;
    }
    const fitted = collectionFit[frame-188]?.[slot];
    if (fitted) {
      [angle,outlineRadius] = fitted;
      opacity = 1;
    }
    const correction = closingSizeFit[frame-193] ?? 0;
    if (frame===193 && (slot===0 || overlap)) angle += 1;
    keys.push({
      t:frame/fps, ...onRim(angle,frame), r:Math.max(0,outlineRadius+correction),
      opacity, fill:visible && frame<=50 ? fill : slot===0 ? fill : 0
    });
  }
  circle("satellite-" + (slot+1),keys);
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
    const fields = type === 'circle' ? ['x','y','r','opacity','fill'] : ['x','y','x2','y2','opacity'];
    let previous = {t:-1, opacity:1, color:null, fill:0};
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
