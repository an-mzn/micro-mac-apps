# Contour

Contour is an offline browser studio for drawing and animating liquid outlines. A circle or straight line keeps its thin outline as it joins nearby strokes. The join grows and pinches away as the geometry moves.

Open `index.html` in a desktop browser with WebGL 2 enabled. There is no build or server step.

- Drag from the centre to set a circle's radius, or switch to **Line** and drag between endpoints. Click and release a shape to select it, then drag it to move it. Dragging from an unselected shape draws a new one. Hold Shift to draw over a selected shape.
- Press Backspace or Delete to remove the selected shape, or right-click it and choose **Delete**.
- **Run script** plays the included orbit choreography. Edit the JavaScript to create your own sequence. Use the timeline to scrub and **Back to drawing** to return to your manual composition.
- **Save PNG** exports the current 720 × 900 frame. **Record video** captures the whole choreography from the beginning, or records live edits until you stop it. The browser chooses a supported MP4 or WebM format.

The script editor's reference lists the keyframe fields and easing options. Scripts return timed primitives through `duration()`, `circle()`, and `line()`. Times are in seconds and geometry uses canvas pixels. Use **Save script** to name the current code and **Load** to reopen a saved script. The library is stored in the current browser profile for the page location. **Import .js** opens a script in the editor without running it. **Export .js** downloads the current code so you can move it to another browser or keep a backup.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Undo drawing edit | ⌘Z or Ctrl+Z |
| Redo drawing edit | ⇧⌘Z, Ctrl+Shift+Z, or Ctrl+Y |
| Delete selected shape | Backspace or Delete |
| Clear selection, cancel a drag, or close the context menu | Esc |
| Play or pause choreography with the canvas focused | Space |

Creating, moving, and deleting a shape each count as one edit. The editor keeps the last 100 edits for the current session. The script editor uses the browser's text-editing shortcuts.

`index.html` contains the interface, `styles.css` styles it, `renderer.js` draws the liquid contours, `choreography.js` validates and samples keyframes, `editor.js` handles drawing, playback, and image/video export, and `script-library.js` handles saved scripts and script files.
