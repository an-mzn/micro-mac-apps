'use strict';

function smoothFalloff(value, start, end) {
  const u = Math.max(0, Math.min(1, (value-start)/(end-start)));
  return 1-u*u*(3-2*u);
}

function createRenderer(canvas, limit) {
  const gl = canvas.getContext('webgl2', {preserveDrawingBuffer:true, alpha:true, premultipliedAlpha:false, antialias:false});
  if (!gl) throw new Error('WebGL 2 is required. Open this file in a browser with hardware acceleration enabled.');
  const program = gl.createProgram();
  const coincidenceRange = 5;
  function attach(type, source) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  attach(gl.VERTEX_SHADER, `#version 300 es
  void main() {
    vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
    gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
  }`);
  attach(gl.FRAGMENT_SHADER, `#version 300 es
  precision highp float;
  uniform int count;
  uniform vec4 geometry[${limit}];
  uniform vec4 style[${limit}];
  uniform float holeScales[${limit}];
  uniform float strokeScales[${limit}];
  uniform vec4 crowding[${limit}];
  uniform vec2 size;
  uniform vec2 origin;
  uniform float pixelScale;
  uniform vec4 background;
  uniform float thickness;
  uniform float feather;
  uniform float magnetism;
  uniform bool inverted;
  uniform bool hasTranslucentStrokes;
  uniform bool needsPairwiseJoins;
  out vec4 color;

  float joinCoverage(float first, float second, float reach, float opacity) {
    float proximity = reach - (second - first);
    if (proximity <= 0.0) return 0.0;
    float fused = first - proximity * proximity / max(4.0 * reach, .001);
    float edge = thickness * .5;
    return opacity * (1.0 - smoothstep(edge - feather, edge + feather, fused));
  }
  void main() {
    vec2 p = origin + vec2(gl_FragCoord.x, size.y - gl_FragCoord.y) / pixelScale;
    float nearest = 10000.0;
    float second = 10000.0;
    float strokeDistances[${limit}];
    float stackPull = 0.0;
    float enclosingInterior = 0.0;
    float overlapPull = 0.0;
    float deepestInterior = 0.0;
    float sharedInterior = 0.0;
    float contactSupport = 0.0;
    vec3 firstColor = vec3(0.0);
    vec3 inkColor = vec3(0.0);
    float ink = 0.0;
    float edge = thickness * .5;
    float colorRadius = magnetism * .85;
    float colorRadiusSquared = max(colorRadius * colorRadius, .001);
    vec3 colorSum = vec3(0.0);
    float weightSum = 0.0;
    for (int i = 0; i < ${limit}; i++) {
      if (i >= count) break;
      vec4 g = geometry[i];
      vec4 s = style[i];
      vec2 delta = p - g.xy;
      float d;
      float fillCoverage = 0.0;

      if (s.a > 0.0) {
        float signedDistance = length(delta) - g.z;
        d = abs(signedDistance);
        fillCoverage = g.w * (1.0 - smoothstep(-feather, feather, signedDistance));
        if (holeScales[i] < 1.0) {
          float shapeFeather = feather * max(strokeScales[i], 0.001);
          float interiorCoverage = 1.0 - smoothstep(-shapeFeather, shapeFeather, signedDistance);
          float holeRadius = g.z * holeScales[i];
          float holeCoverage = smoothstep(0.0, shapeFeather, holeRadius)
            * (1.0 - smoothstep(-shapeFeather, shapeFeather, signedDistance + g.z - holeRadius));
          fillCoverage = max(fillCoverage, interiorCoverage * (1.0 - holeCoverage));
        }
        float scale = max(magnetism, .001);
        float surfaceInfluence = 1.0 - smoothstep(scale, 3.0 * scale, d);
        float interior = 1.0 - smoothstep(-7.0, 0.5, signedDistance);
        enclosingInterior = max(enclosingInterior, smoothstep(4.0,8.0,g.z/scale)
          * (1.0 - smoothstep(-12.0,2.0,signedDistance)) * surfaceInfluence * s.a);
        vec3 pull = crowding[i].xyz * crowding[i].w;
        if (pull.z > 0.0) {
          float depth = (1.0 - smoothstep(-2.5, 1.5, signedDistance))
            * smoothstep(0.0,0.1,pull.z) * (1.0 - smoothstep(2.5 * scale, 3.0 * scale, d)) * s.a;
          sharedInterior = max(sharedInterior,min(depth,deepestInterior));
          deepestInterior = max(deepestInterior,depth);
          contactSupport = max(contactSupport,pull.z * depth);
        }
        stackPull = max(stackPull, pull.x * interior * surfaceInfluence * s.a);
        // Pressure from a circle acts near that circle's own interior.
        float overlapInterior = 1.0 - smoothstep(0.0, 3.5, signedDistance);
        overlapPull = max(overlapPull, pull.y * overlapInterior * surfaceInfluence * s.a);
      } else {
        vec2 axis = g.zw - g.xy;
        d = length(delta - axis * clamp(dot(delta, axis) / max(dot(axis, axis), .001), 0.0, 1.0));
      }
      float opacity = abs(s.a);
      if (hasTranslucentStrokes || needsPairwiseJoins) strokeDistances[i] = d;
      float strokeScale = max(strokeScales[i], 0.001);
      float coverage = opacity * max(fillCoverage, 1.0 - smoothstep(edge - feather, edge + feather, d / strokeScale));
      if (coverage > ink) {
        ink = coverage;
        inkColor = s.rgb;
      }
      // The flat center of this falloff keeps the original outlines from printing through the join.
      float weight = opacity * (1.0 - smoothstep(0.0, 1.0, d * d / colorRadiusSquared));
      colorSum += weight * s.rgb;
      weightSum += weight;
      if (d < nearest) {
        second = nearest;
        nearest = d; firstColor = s.rgb;
      } else if (d < second) {
        second = d;
      }
    }
    // A larger intersecting circle increases the pull on its interior side.
    stackPull *= 1.0 + 1.7 * enclosingInterior;
    // Reinforce the shared interior between intersecting, comparably sized circles.
    float liquidPull = stackPull + overlapPull + 3.5 * sharedInterior * contactSupport;
    float reach = magnetism * (1.0 + liquidPull);
    float junction = joinCoverage(nearest, second, reach, 1.0);
    if (needsPairwiseJoins && junction > ink) {
      junction = 0.0;
      // Near-identical outlines retain a single silhouette as they align.
      // Their accumulated interior pull still behaves like a stack.
      for (int i = 1; i < count; i++) {
        float d = strokeDistances[i];
        for (int j = 0; j < i; j++) {
          float neighbour = strokeDistances[j];
          float baseline = 1.0;
          if (style[i].a > 0.0 && style[j].a > 0.0) {
            vec3 delta = geometry[i].xyz - geometry[j].xyz;
            baseline = smoothstep(0.0, ${coincidenceRange.toFixed(1)}, length(delta.xy) + abs(delta.z));
          }
          float opacity = min(abs(style[i].a), abs(style[j].a));
          float pairReach = magnetism * opacity * min(crowding[i].w, crowding[j].w) * (baseline + liquidPull);
          junction = max(junction, joinCoverage(min(d,neighbour), max(d,neighbour), pairReach, opacity));
        }
      }
    } else if (hasTranslucentStrokes && junction > ink) {
      float previous = 10000.0;
      junction = 0.0;
      // Strokes arrive in descending opacity. Each can join the closest
      // earlier stroke without interrupting joins at higher opacity.
      for (int i = 0; i < count; i++) {
        float d = strokeDistances[i];
        float opacity = abs(style[i].a);
        junction = max(junction, joinCoverage(min(previous,d), max(previous,d), reach * opacity, opacity));
        previous = min(previous,d);
      }
    }
    float alpha = max(ink, junction);
    vec3 foreground = ink > 0.0 ? inkColor : firstColor;
    if (magnetism > 0.0 && weightSum > .0001) foreground = colorSum / weightSum;
    color = background.a > .5
      ? vec4(mix(background.rgb, foreground, alpha), 1.0)
      : vec4(foreground, alpha);
    if (inverted) color.rgb = vec3(1.0) - color.rgb;
  }`);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  const size = gl.getUniformLocation(program, 'size');
  const origin = gl.getUniformLocation(program, 'origin');
  const pixelScale = gl.getUniformLocation(program, 'pixelScale');
  const background = gl.getUniformLocation(program, 'background');
  const thickness = gl.getUniformLocation(program, 'thickness');
  const feather = gl.getUniformLocation(program, 'feather');
  const magnetism = gl.getUniformLocation(program, 'magnetism');
  const inverted = gl.getUniformLocation(program, 'inverted');
  const hasTranslucentStrokes = gl.getUniformLocation(program, 'hasTranslucentStrokes');
  const needsPairwiseJoins = gl.getUniformLocation(program, 'needsPairwiseJoins');
  const count = gl.getUniformLocation(program, 'count');
  const geometry = gl.getUniformLocation(program, 'geometry[0]');
  const style = gl.getUniformLocation(program, 'style[0]');
  const crowding = gl.getUniformLocation(program, 'crowding[0]');
  const strokeScales = gl.getUniformLocation(program, 'strokeScales[0]');
  const holeScales = gl.getUniformLocation(program, 'holeScales[0]');
  const holes = new Float32Array(limit);
  const widths = new Float32Array(limit);
  const crowdWeights = new Float32Array(limit * 4);
  const coords = new Float32Array(limit * 4);
  const styles = new Float32Array(limit * 4);
  const rgb = hex => {
    const color = Number.parseInt(hex.slice(1), 16);
    return [(color >> 16) / 255, ((color >> 8) & 255) / 255, (color & 255) / 255];
  };
  return (all, view) => {
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform2f(size, canvas.width, canvas.height);
    gl.uniform2f(origin, view.x, view.y);
    gl.uniform1f(pixelScale, view.pixelScale ?? 1);
    gl.uniform4f(background, ...rgb(view.background), Number(!view.transparent));
    gl.uniform1f(thickness, view.thickness);
    gl.uniform1f(feather, view.feather ?? .5);
    gl.uniform1f(magnetism, view.magnetism * .6);
    gl.uniform1i(inverted, Number(view.inverted));
    const groups = new Map();
    for (const shape of all) {
      if (shape.opacity <= 0 || (shape.type === 'circle' ? shape.r <= .25 :
        Math.hypot(shape.x2-shape.x, shape.y2-shape.y) <= .25)) continue;
      const key = shape.type === 'circle'
        ? [shape.x,shape.y,shape.r,shape.fill ?? 0,shape.holeScale ?? 1,shape.magneticWeight ?? 1,shape.strokeScale ?? 1,shape.stackWeight ?? 1,shape.opacity,shape.color ?? view.stroke].join()
        : shape;
      const group = groups.get(key);
      if (group) group.count++;
      else groups.set(key,{shape,count:1});
    }
    const visible = [...groups.values()];
    const translucent = view.magnetism > 0 && visible.some(({shape}) => shape.opacity < 1);
    if (translucent) visible.sort((a,b) => b.shape.opacity-a.shape.opacity);
    gl.uniform1i(hasTranslucentStrokes, Number(translucent));
    let pairwiseJoins = false;
    // An aligned stack contributes one contour's worth of contact pressure.
    const contactWeights = visible.map(({shape}) => {
      if (shape.type !== 'circle' || view.magnetism <= 0) return 0;
      let matchingOutlines = 1;
      for (const {shape:neighbour} of visible) {
        if (neighbour === shape || neighbour.type !== 'circle') continue;
        const difference = Math.hypot(shape.x-neighbour.x,shape.y-neighbour.y) + Math.abs(shape.r-neighbour.r);
        matchingOutlines += smoothFalloff(difference,0,coincidenceRange);
      }
      return shape.opacity / matchingOutlines;
    });
    visible.forEach(({shape,count}, i) => {
      const offset = 4 * i;
      const magneticWeight = shape.magneticWeight ?? 1;
      pairwiseJoins ||= magneticWeight < 1 && view.magnetism > 0;
      coords.set([shape.x, shape.y, shape.type === 'circle' ? shape.r : shape.x2, shape.type === 'circle' ? shape.fill ?? 0 : shape.y2], offset);
      let stackPull = 0, overlapPull = 0, contactSupport = 0;
      if (shape.type === 'circle' && view.magnetism > 0) {
        const reach = view.magnetism * .6;
        const range = Math.max(1,reach*.55);
        let stacked = (count-1)*shape.opacity, overlapping = 0, contacts = 0;
        for (let j=0; j<visible.length; j++) {
          const {shape:neighbour, count:neighbourCount} = visible[j];
          if (neighbour === shape || neighbour.type !== 'circle') continue;
          const distance = Math.hypot(shape.x-neighbour.x, shape.y-neighbour.y);
          const radiusDifference = Math.abs(shape.r-neighbour.r);
          pairwiseJoins ||= distance + radiusDifference < coincidenceRange;
          const similarity = smoothFalloff(radiusDifference,reach*.35,reach);
          const penetration = (shape.r + neighbour.r - distance) / Math.min(shape.r,neighbour.r);
          contacts += contactWeights[j] * similarity * (1-smoothFalloff(penetration,.08,.48))
            * smoothFalloff(penetration,.84,1.30);
          stacked += neighbourCount * neighbour.opacity * smoothFalloff(distance+radiusDifference,0,range);
          overlapping += contactWeights[j] * similarity * (1-smoothFalloff(distance,0,reach*.8))
            * smoothFalloff(distance,reach*1.85,reach*3.0);
        }
        const curvature = smoothFalloff(shape.r,reach*1.23,reach*1.88);
        // Limit the pressure a pile of nearly identical contours can add.
        stackPull = .82 * Math.min(7,Math.max(0,stacked-1)) * curvature;
        // Lens reinforcement belongs to compact overlaps. Large circles
        // retain the normal contour join even when their interiors intersect.
        const compactContact = (1-smoothFalloff(shape.r,reach*2.43,reach*2.54))
          * smoothFalloff(shape.r,reach*3.25,reach*5.5);
        contactSupport = Math.min(2.25,contacts) * compactContact;
        overlapPull = 1.1 * (1-Math.exp(-Math.max(0,overlapping-1.02))) * smoothFalloff(shape.r,reach*2.25,reach*2.45);
      }
      crowdWeights.set([stackPull * (shape.stackWeight ?? 1),overlapPull,contactSupport,magneticWeight],offset);
      widths[i] = shape.strokeScale ?? 1;
      holes[i] = shape.holeScale ?? 1;
      styles.set([...rgb(shape.color ?? view.stroke), shape.type === 'line' ? -shape.opacity : shape.opacity], offset);
    });
    gl.uniform1i(needsPairwiseJoins, Number(pairwiseJoins));
    gl.uniform1i(count, visible.length);
    gl.uniform4fv(geometry, coords);
    gl.uniform4fv(style, styles);
    gl.uniform4fv(crowding, crowdWeights);
    gl.uniform1fv(strokeScales, widths);
    gl.uniform1fv(holeScales, holes);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
}
