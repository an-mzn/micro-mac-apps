# Contour

Contour is an offline browser studio for drawing and animating liquid outlines. A circle or straight line keeps its thin outline as it joins nearby strokes. The join grows and pinches away as the geometry moves.

Open `index.html` in a desktop browser with WebGL 2 enabled. There is no build or server step.

- Drag from the centre to set a circle's radius, or switch to **Line** and drag between endpoints. Click a shape to select it and drag to move it. Hold Shift to draw over an existing shape.
- Press Backspace or Delete to remove the selected shape, or right-click it and choose **Delete**.
- **Run script** plays the included orbit choreography. Edit the JavaScript to create your own sequence. Use the timeline to scrub and **Back to drawing** to return to your manual composition.
- **Save PNG** exports the current 720 × 900 frame. **Record video** captures the whole choreography from the beginning, or records live edits until you stop it. The browser chooses a supported MP4 or WebM format.

The script editor's reference lists the keyframe fields and easing options. Scripts return timed primitives through `duration()`, `circle()`, and `line()`. Times are in seconds and geometry uses canvas pixels. Keep a copy of your script before closing or reloading the page.
