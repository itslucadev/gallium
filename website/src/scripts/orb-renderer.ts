import fragmentSource from "./liquid-orb.frag.glsl?raw";

const VERTEX_SOURCE = `#version 300 es
void main() {
  vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}`;

export interface OrbFrame {
  /** Seconds of motion so far, already scaled by the pulse. */
  phase: number;
  /** 0 is calm, 1 is excited. */
  pulse: number;
  time: number;
}

export interface OrbRenderer {
  draw: (frame: OrbFrame) => void;
  /** Sets the edge length of the square picture in device pixels. */
  resize: (size: number) => void;
}

const compile = (
  gl: WebGL2RenderingContext,
  type: GLenum,
  source: string
): WebGLShader | null => {
  const shader = gl.createShader(type);

  if (shader) {
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
  }

  return shader;
};

/** The original's rotY followed by rotX, as one matrix in column order. */
const rotation = (phase: number): number[] => {
  const y = phase * 0.54;
  const x = Math.sin(phase * 0.42) * 0.36;
  const cy = Math.cos(y);
  const sy = Math.sin(y);
  const cx = Math.cos(x);
  const sx = Math.sin(x);

  return [cy, sx * sy, -cx * sy, 0, cx, sx, sy, -sx * cy, cx * cy];
};

/** Returns `null` where WebGL is missing or only emulated on the CPU. The still image then stays. */
export const createOrbRenderer = (
  canvas: HTMLCanvasElement
): OrbRenderer | null => {
  const gl = canvas.getContext("webgl2", {
    alpha: true,
    antialias: false,
    depth: false,
    failIfMajorPerformanceCaveat: true,
    powerPreference: "low-power",
    premultipliedAlpha: true,
  });

  if (!gl) {
    return null;
  }

  const vertex = compile(gl, gl.VERTEX_SHADER, VERTEX_SOURCE);
  const fragment = compile(gl, gl.FRAGMENT_SHADER, fragmentSource);
  const program = gl.createProgram();

  if (!(vertex && fragment && program)) {
    return null;
  }

  gl.attachShader(program, vertex);
  gl.attachShader(program, fragment);
  gl.linkProgram(program);

  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
    return null;
  }

  gl.useProgram(program);

  const time = gl.getUniformLocation(program, "uTime");
  const phase = gl.getUniformLocation(program, "uPhase");
  const pulse = gl.getUniformLocation(program, "uPulse");
  const resolution = gl.getUniformLocation(program, "uResolution");
  const matrix = gl.getUniformLocation(program, "uRotation");

  return {
    draw: (frame) => {
      gl.uniform1f(time, frame.time);
      gl.uniform1f(phase, frame.phase);
      gl.uniform1f(pulse, frame.pulse);
      gl.uniformMatrix3fv(matrix, false, rotation(frame.phase));
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    },
    resize: (size) => {
      canvas.width = size;
      canvas.height = size;
      gl.viewport(0, 0, size, size);
      gl.uniform2f(resolution, size, size);
    },
  };
};
