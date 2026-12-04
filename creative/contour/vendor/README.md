# Video export dependency

The offline browser bundle uses Mediabunny 1.66.5 (MPL-2.0). The license is included in this directory. Corresponding source is available in the [upstream source distribution](https://registry.npmjs.org/mediabunny/-/mediabunny-1.66.5.tgz).

The bundle is an esbuild 0.27.1 minified IIFE named `ContourVideo`. Its entry file re-exports `BufferTarget`, `CanvasSource`, `Output`, `Mp4OutputFormat`, `WebMOutputFormat`, and `canEncodeVideo` from the distribution's `dist/bundles/mediabunny.mjs`.
