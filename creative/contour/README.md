# Contour

Contour is an offline browser studio for drawing and animating liquid outlines. A circle or straight line keeps its thin outline as it joins nearby strokes. The join grows and pinches away as the geometry moves.

Open `index.html` in a desktop browser with WebGL 2 enabled. There is no build or server step.

- Drag from the centre to set a circle's radius, or switch to **Line** and drag between endpoints. Click and release a shape to select it, then drag it to move it. Dragging from an unselected shape draws a new one. Press Esc to clear selection before drawing over a selected shape.
- Use **Select** (V) to drag a shape or selection directly. Drag from empty space to select the shapes inside or crossing the box. Shift-click to add or remove individual shapes, or Shift-drag a box from empty space to add shapes to the selection.
- Press Backspace or Delete to remove the selected shapes, or right-click it and choose **Delete**.
- **Clear canvas** removes the drawing in one undoable step.
- **Run script** plays the included choreography. The small circles finish growing together at the top. They begin moving around the rim together at slightly different speeds. They ease into fixed positions at one-eighth-turn intervals, with paths ranging from an eighth-turn to a full lap. They pause briefly at twelve o’clock, then ease into the same motion backwards. The circles retrace their arcs anticlockwise, pack together, and shrink back into the opening pose. Edit the JavaScript to create your own sequence. Use the timeline to scrub and **Back to drawing** to return to your manual composition.
- Click either pixel dimension in the drawing toolbar and type a value from 64 to 2160. The canvas resizes as you type valid values. Resizing crops or extends the canvas around the same centre without scaling the artwork. Drawing defaults to 1024 × 1280 pixels. Script mode doubles the drawing resolution on each axis, giving 2048 × 2560 pixels by default.
- **Canvas** sets the background color, which defaults to RGB (7, 7, 7). **Strokes** sets the default color for circles and lines. Select one or more shapes to give them a separate color with **Selected**. In scripts, set `color` on a keyframe to a six-digit hex value, or use `null` to return to the default. **Invert colors** reverses all artwork and canvas colors in the preview and exports, including script colors.
- **Thickness** sets the width of every stroke in pixels. **Fluid magnetism** controls how far nearby strokes reach to form liquid joins. It ranges from 0% for plain outlines to 500% for long-range joins. Both settings apply to drawings, scripts, and exports.
- The **Export** icon opens the PNG and video actions. **Save PNG** includes the canvas background. **Transparent PNG** exports the shapes and their joins with an alpha channel. Both use the current canvas dimensions. **Record video** captures the whole choreography from the beginning, or records live edits until you stop it. The browser chooses a supported MP4 or WebM format.

The script editor's reference lists the keyframe fields and easing options. Scripts return timed primitives through `duration()`, `circle()`, and `line()`. Times are in seconds and geometry uses canvas pixels. Use **Save script** to name the current code and **Load** to reopen a saved script. The library is stored in the current browser profile for the page location. **Import .js** opens a script in the editor without running it. **Export .js** downloads the current code so you can move it to another browser or keep a backup.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Undo drawing edit | ⌘Z or Ctrl+Z |
| Redo drawing edit | ⇧⌘Z, Ctrl+Shift+Z, or Ctrl+Y |
| Select, circle, or line tool | V, C, or L |
| Copy or paste selected shapes in the current editor | ⌘C or ⌘V (Ctrl+C or Ctrl+V) |
| Snap a move or a new line to the nearest 45° | Shift-drag |
| Move selected shapes by 1 or 10 canvas pixels | Arrow keys or Shift + arrow keys |
| Duplicate and move the selection | Option-drag (Alt-drag) |
| Delete selected shapes | Backspace or Delete |
| Clear selection, cancel a drag, or close the context menu | Esc |
| Play or pause choreography with the canvas focused | Space |

Creating, moving, and deleting a shape each count as one edit. The editor keeps the last 100 edits for the current session. The script editor uses the browser's text-editing shortcuts.

`index.html` contains the interface, `styles.css` styles it, `renderer.js` draws the liquid contours, `choreography.js` validates and samples keyframes, `editor.js` handles drawing, playback, and image/video export, and `script-library.js` handles saved scripts and script files.


## Reference demo and video export

The untouched example uses neutral white strokes and softer outlines when the corresponding drawing controls are at their defaults. The demo uses frame-by-frame measurements from the 30 fps reference for the main ring radius, visible satellite count, angular spacing, and satellite radius. The hidden outlines in the initial fused bead are inferred.

Video exports use a fixed frame clock. The export menu offers 30 fps for reference comparison, 60 fps by default, and 120 fps where the browser supports encoding the selected dimensions. Scripted export renders from the timeline. Live recording captures drawing changes and replays them on the export clock when stopped. Video encoding requires WebCodecs. Contour tries H.264 MP4 first and VP9 WebM when H.264 is unavailable.

Circle keyframes can use an optional `fill` value from 0 (outline) to 1 (filled disk). A circle can use `orbit: {x, y, radius, angle}` in place of its centre coordinates. Angles are clockwise from twelve o’clock in radians. Adjacent orbit keyframes interpolate along the shortest arc. Set `orbit: null` with explicit centre coordinates to resume Cartesian motion.
