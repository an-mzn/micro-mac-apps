# Open Frame

Open Frame is a native SwiftUI and AVFoundation camera viewer for macOS 14 or later. Open `OpenFrame.xcodeproj` and run the OpenFrame scheme to build from source for Apple silicon or Intel. The project has no third-party dependencies.

## Use the camera

- The camera starts when the window opens. Grant camera access when macOS asks. **Stop Camera** pauses the feed until you select **Start Camera** again. macOS retains the choice for the same signed app. Open Frame asks only while permission is undetermined.
- Use **Camera** and **Format** to switch devices and capture formats. **Formats** lists every advertised video format, including entries with the same resolution, their pixel formats, reduced aspect ratios and supported frame-rate ranges.
- Select **Compare** for an in-memory standard frame alongside the live selected feed. **Sample Standard** refreshes the reference from the built-in camera. It prefers an advertised 1080p format, then 720p, then falls back to an AVFoundation session preset. This baseline is a reproducible standard webcam configuration. FaceTime and Photo Booth can choose their own framing and effects.
- Select **Full-Screen Preview** to enlarge the entire delivered frame. The renderer fits the whole pixel buffer with its pixel aspect ratio and letterboxes as needed.
- On supported built-in Desk View hardware, **Full Ultra-Wide** displays the larger setup-mode image inside Open Frame. **Desk Crop** returns to the processed overhead view. **Apple Setup** opens the system setup window, which can show the ultra-wide view when direct access is unavailable. Compare these views visually against the standard reference because they use different projections.

## Find the greatest accessible coverage

1. Aim the camera at a stationary, flat and detailed scene. Window frames, a poster or a grid on a wall work well. Keep the lid and scene still during sampling.
2. Open **Measure Coverage…** and select **Sample All Formats**. Open Frame samples the baseline and all formats on the selected camera, checks the delivered dimensions, and estimates each frame’s relative horizontal and vertical spans from scene alignment. It leaves weak matches unranked.
3. Check or replace an estimate by clicking two matching landmarks in each image, in the same order. Choose points well separated on both axes. **Save & Next** records the two-axis measurement. Large deviations between automatic and manual results can indicate movement, lens distortion or a mismatched landmark.
4. Compare **Width**, **Height** and **Area** in the results. The area ranking uses the product of the horizontal and vertical spans on the reference plane. **Show Best** displays the leading assessed format alongside the standard reference. If different formats lead on width and height, choose the framing that suits the subject. Percentages are relative scene spans, and an assessed subset provides a provisional ranking.

The app starts with the full ultra-wide setup feed when supported, prioritizing the Mac’s built-in Desk View device. If Desk View is absent or fails to start, it opens the front-facing feed. The **Built-in View** button switches directly to that feed. On the MacBook Pro format family measured here, the built-in feed opens at 1552 × 1552. On other cameras, it starts with a provisional format near 4:3. Resolution and frame rate do not contribute to the measured ranking. Samples and measurements stay in memory until the camera is stopped, changed or resampled.

## Camera API limits

Open Frame requests app control of Center Stage, switches it off, and reports whether it is active. Native macOS AVFoundation omits the public per-format field-of-view value, zoom setting, lens-distortion toggle and iOS dynamic-aspect-ratio controls. Open Frame probes runtime controls for the built-in camera’s minimum zoom and the full ultra-wide Desk View mode. It reports the actual built-in zoom where available and restores settings it changes when the session ends. These runtime controls can change with macOS. The preview applies no additional zoom. The camera driver and ISP can still crop, reproject or combine sensor data upstream. A full delivered frame gives no evidence that the entire physical sensor was read out. Desk View is an Apple-processed overhead view, and its transformed image cannot be ranked as a wider front-facing frame by comparing pixel dimensions.

Open Frame uses local processing. It has no recording, microphone input or network code. Its sandbox entitlements permit camera access and omit inbound and outbound network access.

[Apple’s Continuity Camera capture guide](https://developer.apple.com/documentation/avfoundation/supporting-continuity-camera-in-your-macos-app) · [Desk View device](https://developer.apple.com/documentation/avfoundation/avcapturedevice/devicetype-swift.struct/deskviewcamera) · [Center Stage active state](https://developer.apple.com/documentation/avfoundation/avcapturedevice/iscenterstageactive)

## Camera permission across builds

macOS retains camera permission for a consistently signed app. Xcode’s default local build is ad hoc signed. When replacing an installed copy, keep its bundle identifier and signing identity to retain the existing permission.

## Initial live verification on MacBook Pro

See [Camera sensor audit](SENSOR-AUDIT.md) for the follow-up investigation and the ultra-wide setup feed.

The app discovered seven built-in formats and one 1920 × 1440 Desk View format. The installed build delivered a standard 1280 × 720 reference and six usable built-in samples in the completed sweep. The 1552 × 1552 format led by estimated area at about 102% horizontal and 178% vertical coverage relative to that reference. The horizontal difference is within ordinary registration uncertainty. The tall modes showed similar vertical reach with less width. The advertised 1920 × 1080 format delivered frames during development, but returning to it did not consistently settle during format switching, so this run left it unranked.

The app also delivered the 1920 × 1440 Desk View feed next to the standard reference, entered native full screen, and captured after a signed relaunch without asking for camera permission again.
