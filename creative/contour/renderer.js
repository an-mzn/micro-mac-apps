'use strict';

function createRenderer(canvas, limit) {
  const gl = canvas.getContext('webgl2', {preserveDrawingBuffer:true, alpha:true, premultipliedAlpha:false, antialias:false});
  if (!gl) throw new Error('WebGL 2 is required. Open this file in a browser with hardware acceleration enabled.');
  const program = gl.createProgram();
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
  uniform float crowding[${limit}];
  uniform vec2 size;
  uniform vec2 origin;
  uniform vec4 background;
  uniform float thickness;
  uniform float feather;
  uniform float magnetism;
  uniform bool inverted;
  out vec4 color;
  void main() {
    vec2 p = origin + vec2(gl_FragCoord.x, size.y - gl_FragCoord.y);
    float nearest = 10000.0;
    float second = 10000.0;
    float firstOpacity = 0.0;
    float secondOpacity = 0.0;
    float firstStack = 0.0;
    float secondStack = 0.0;
    float firstCurvature = 1.0;
    float secondCurvature = 1.0;
    float packedDistance = 10000.0;
    float separateDistance = 10000.0;
    float packedWeight = 0.0;
    float packedOpacity = 0.0;
    float separateOpacity = 0.0;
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
      float localCrowding = 0.0;
      float curvature = 1.0;
      if (s.a > 0.0) {
        float signedDistance = length(delta) - g.z;
        d = abs(signedDistance);
        fillCoverage = g.w * (1.0 - smoothstep(-feather, feather, signedDistance));
        // A stack loses its collective pull as its curvature falls during growth.
        float scale = max(magnetism, .001);
        curvature = 1.0 - smoothstep(scale * 1.68, scale * 2.02, g.z);
        localCrowding = crowding[i] * curvature * (1.0 - smoothstep(-3.0, 0.0, signedDistance));
      } else {
        vec2 axis = g.zw - g.xy;
        d = length(delta - axis * clamp(dot(delta, axis) / max(dot(axis, axis), .001), 0.0, 1.0));
      }
      float opacity = abs(s.a);
      float coverage = opacity * max(fillCoverage, 1.0 - smoothstep(edge - feather, edge + feather, d));
      if (coverage > ink) {
        ink = coverage;
        inkColor = s.rgb;
      }
      // The flat center of this falloff keeps the original outlines from printing through the join.
      float weight = opacity * (1.0 - smoothstep(0.0, 1.0, d * d / colorRadiusSquared));
      colorSum += weight * s.rgb;
      weightSum += weight;
      if (localCrowding > 0.0 && d < packedDistance) {
        packedDistance = d;
        packedWeight = localCrowding;
        packedOpacity = opacity;
      } else if (crowding[i] == 0.0 && d < separateDistance) {
        separateDistance = d;
        separateOpacity = opacity;
      }
      if (d < nearest) {
        second = nearest; secondOpacity = firstOpacity;
        secondStack = firstStack; secondCurvature = firstCurvature;
        nearest = d; firstOpacity = opacity; firstColor = s.rgb;
        firstStack = crowding[i]; firstCurvature = curvature;
      } else if (d < second) {
        second = d; secondOpacity = opacity; secondStack = crowding[i]; secondCurvature = curvature;
      }
    }
    // Both contours must be close for the blend to add material.
    float strength = min(firstOpacity, secondOpacity);
    float reach = magnetism * strength;
    if (min(firstStack, secondStack) > 0.0) {
      reach *= mix(1.0, max(firstCurvature, secondCurvature), clamp(min(firstStack, secondStack) / 2.0, 0.0, 1.0));
    }
    float proximity = max(reach - (second - nearest), 0.0);
    float fused = nearest - proximity * proximity / max(4.0 * reach, .001);
    float junction = proximity > 0.0 ? strength * (1.0 - smoothstep(edge - feather, edge + feather, fused)) : 0.0;
    // A tight stack pulls more liquid from a separate contour within its reach.
    if (packedWeight > 0.0 && separateOpacity > 0.0) {
      float distance = min(packedDistance, separateDistance);
      float contact = 1.0 - smoothstep(magnetism * .65, magnetism * 1.35, distance);
      float opacity = min(packedOpacity, separateOpacity);
      float groupReach = magnetism * opacity * (1.0 + .52 * packedWeight * contact);
      float groupProximity = max(groupReach - abs(packedDistance-separateDistance), 0.0);
      float groupSurface = min(packedDistance,separateDistance)
        - groupProximity * groupProximity / max(4.0 * groupReach, .001);
      if (groupProximity > 0.0) {
        junction = max(junction, opacity * (1.0 - smoothstep(edge - feather, edge + feather, groupSurface)));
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
  const background = gl.getUniformLocation(program, 'background');
  const thickness = gl.getUniformLocation(program, 'thickness');
  const feather = gl.getUniformLocation(program, 'feather');
  const magnetism = gl.getUniformLocation(program, 'magnetism');
  const inverted = gl.getUniformLocation(program, 'inverted');
  const count = gl.getUniformLocation(program, 'count');
  const geometry = gl.getUniformLocation(program, 'geometry[0]');
  const style = gl.getUniformLocation(program, 'style[0]');
  const crowding = gl.getUniformLocation(program, 'crowding[0]');
  const crowdWeights = new Float32Array(limit);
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
    gl.uniform4f(background, ...rgb(view.background), Number(!view.transparent));
    gl.uniform1f(thickness, view.thickness);
    gl.uniform1f(feather, view.feather ?? .5);
    gl.uniform1f(magnetism, view.magnetism * .6);
    gl.uniform1i(inverted, Number(view.inverted));
    const visible = all.filter(shape => shape.opacity > 0 &&
      (shape.type === 'circle' ? shape.r > .25 : Math.hypot(shape.x2-shape.x, shape.y2-shape.y) > .25));
    visible.forEach((shape, i) => {
      const offset = 4 * i;
      coords.set([shape.x, shape.y, shape.type === 'circle' ? shape.r : shape.x2, shape.type === 'circle' ? shape.fill ?? 0 : shape.y2], offset);
      crowdWeights[i] = 0;
      if (shape.type === 'circle' && view.magnetism > 0) {
        const range = Math.max(1, view.magnetism * .33);
        for (const neighbour of visible) {
          if (neighbour === shape || neighbour.type !== 'circle') continue;
          const separation = Math.hypot(shape.x-neighbour.x, shape.y-neighbour.y)
            + Math.abs(shape.r-neighbour.r);
          const u = Math.min(1, separation/range);
          crowdWeights[i] += neighbour.opacity * (1-u*u*(3-2*u));
        }
        // Two contours retain the existing pairwise response.
        crowdWeights[i] = Math.min(6, Math.max(0, crowdWeights[i]-1));
      }
      styles.set([...rgb(shape.color ?? view.stroke), shape.type === 'line' ? -shape.opacity : shape.opacity], offset);
    });
    gl.uniform1i(count, visible.length);
    gl.uniform4fv(geometry, coords);
    gl.uniform4fv(style, styles);
    gl.uniform1fv(crowding, crowdWeights);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
}
