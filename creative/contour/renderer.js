'use strict';

function createRenderer(canvas, limit) {
  const {width, height} = canvas;
  const gl = canvas.getContext('webgl2', {preserveDrawingBuffer:true, alpha:false, antialias:false});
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
  out vec4 color;
  void main() {
    vec2 p = vec2(gl_FragCoord.x, ${height}.0 - gl_FragCoord.y);
    float nearest = 10000.0;
    float second = 10000.0;
    float firstOpacity = 0.0;
    float secondOpacity = 0.0;
    float ink = 0.0;
    for (int i = 0; i < ${limit}; i++) {
      if (i >= count) break;
      vec4 g = geometry[i];
      vec4 s = style[i];
      vec2 delta = p - g.xy;
      float d;
      if (s.x < 0.5) {
        d = abs(length(delta) - g.z);
      } else {
        vec2 axis = g.zw - g.xy;
        d = length(delta - axis * clamp(dot(delta, axis) / max(dot(axis, axis), .001), 0.0, 1.0));
      }
      ink = max(ink, s.y * (1.0 - smoothstep(.35, 1.35, d)));
      if (d < nearest) {
        second = nearest; secondOpacity = firstOpacity;
        nearest = d; firstOpacity = s.y;
      } else if (d < second) {
        second = d; secondOpacity = s.y;
      }
    }
    // Both contours must be close for the blend to add material.
    float strength = min(firstOpacity, secondOpacity);
    float reach = 30.0 * strength;
    float proximity = max(reach - (second - nearest), 0.0);
    float fused = nearest - proximity * proximity / max(4.0 * reach, .001);
    float junction = strength * (1.0 - smoothstep(.4, 1.5, fused));
    color = vec4(mix(vec3(.064, .066, .061), vec3(.961, .96, .93), max(ink, junction)), 1.0);
  }`);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  gl.viewport(0, 0, width, height);
  const count = gl.getUniformLocation(program, 'count');
  const geometry = gl.getUniformLocation(program, 'geometry[0]');
  const style = gl.getUniformLocation(program, 'style[0]');
  const coords = new Float32Array(limit * 4);
  const styles = new Float32Array(limit * 4);
  return all => {
    const visible = all.filter(shape => shape.opacity > 0 &&
      (shape.type === 'circle' ? shape.r > .25 : Math.hypot(shape.x2-shape.x, shape.y2-shape.y) > .25));
    visible.forEach((shape, i) => {
      const offset = 4 * i;
      coords.set([shape.x, shape.y, shape.type === 'circle' ? shape.r : shape.x2, shape.y2 ?? 0], offset);
      styles.set([Number(shape.type === 'line'), shape.opacity, 0, 0], offset);
    });
    gl.uniform1i(count, visible.length);
    gl.uniform4fv(geometry, coords);
    gl.uniform4fv(style, styles);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
}
