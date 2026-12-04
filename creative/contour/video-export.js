'use strict';

async function encodeContourVideo({surface, fps, duration, paint, signal, progress}) {
  const {BufferTarget, CanvasSource, Output, Mp4OutputFormat, WebMOutputFormat, canEncodeVideo} = ContourVideo;
  const parameters = {width:surface.width, height:surface.height, frameRate:fps, bitrate:16000000};
  signal.throwIfAborted();
  let codec;
  for (const candidate of ['avc', 'vp9', 'vp8']) {
    if (await canEncodeVideo(candidate, parameters)) {
      codec = candidate;
      break;
    }
  }
  if (!codec) throw new Error('The browser cannot encode this canvas size and frame rate.');
  signal.throwIfAborted();
  const mp4 = codec === 'avc';
  const target = new BufferTarget();
  const output = new Output({format:mp4 ? new Mp4OutputFormat() : new WebMOutputFormat(), target});
  const source = new CanvasSource(surface, {codec, bitrate:parameters.bitrate});
  output.addVideoTrack(source, {frameRate:fps});

  try {
    await output.start();
    const count = Math.max(1, Math.ceil(duration * fps - 1e-8));
    for (let frame = 0; frame < count; frame++) {
      signal.throwIfAborted();
      const timestamp = frame / fps;
      paint(timestamp);
      await source.add(timestamp, 1 / fps);
      if (frame % 12 === 0) progress(frame, count);
    }
    signal.throwIfAborted();
    source.close();
    await output.finalize();
    signal.throwIfAborted();
    const extension = mp4 ? 'mp4' : 'webm';
    return {blob:new Blob([target.buffer], {type:'video/' + extension}), extension};
  } catch (error) {
    if (output.state !== 'finalized') await output.cancel();
    throw error;
  }
}
