# MacBook Pro camera sensor coverage

Tested 10 December 2026 on a 14-inch MacBook Pro with M5 Pro (Mac17,13), macOS 27.2.1 (26B8132). The I/O Registry identifies the camera interface as AppleH16CamIn with ISP firmware 6.105. Apple specifies a 12 MP Center Stage camera with Desk View and 1080p video. Those specifications leave the physical pixel layout, usable image circle and angle of view unspecified. [Apple hardware specifications](https://support.apple.com/en-us/148301)

## Widest feed verified

Open Frame now starts in the **1920 × 1440 ultra-wide setup feed** if the built-in Desk View device accepts that mode. Apple identifies its setup window as the camera’s full ultra-wide field of view. The installed app receives camera frames directly from the device in the corresponding mode and fits the entire delivered raster. The overhead crop was used during testing. Open Frame presents the wide setup feed and the conventional front-facing feed. Apple’s separate setup window also exposes the wide view. [Apple’s Desk View presentation API](https://developer.apple.com/documentation/avfoundation/avcapturedeskviewapplication/present%28launchconfiguration%3Acompletionhandler%3A%29?language=objc)

The two Desk View paths deliver identical raster dimensions at 30 fps. I checked the system setup window via Accessibility, read the device’s setup mode, and switched between the two device modes repeatedly in a sandboxed, camera-authorised probe. In-memory image statistics changed consistently between the two modes and returned when the original mode was restored. The images use different projections, so the app’s ordinary same-projection measurements could not establish a reliable angular ratio between them. The Desk View zoom setter reported a permitted range of 1.0–2.0. Requests for 0.8 and 0.5 were rejected and the value remained 1.0.

**Built-in View** gives a conventional front-facing view. The app selects the 1552 × 1552 format on the tested format family and requests minimum zoom. A live probe found 1.5× internal zoom with Center Stage disabled and confirmed that the device could reach 1.0×. In an interleaved 1920 × 1080 comparison using the same scene, switching from internal 1.5× to 1.0× gave approximately 47% more horizontal scene span and 50% more vertical scene span. The optical view expanded while the output dimensions stayed constant. The device’s display multiplier is 0.5, so Open Frame shows the minimum as **0.5× zoom**, matching macOS’s framing convention. [Apple’s manual camera framing controls](https://support.apple.com/en-us/guide/mac-help/mchlp2980/mac) · [Apple’s display zoom multiplier](https://developer.apple.com/documentation/AVFoundation/AVCaptureDevice/displayVideoZoomFactorMultiplier)

## Other routes checked

| Route | Evidence from this Mac |
| --- | --- |
| AVFoundation video formats | The built-in camera offers seven 420v formats. The Desk View camera offers one 1920 × 1440 420v format. A runtime query returned zero for every per-format horizontal angle, which AVFoundation defines as unknown. |
| CoreMediaIO input streams | A separate CoreMediaIO probe found the same two devices and the same eight formats. All advertised clean apertures matched the full output rasters. No alternate camera stream, Bayer format or zoom control object was exposed in the inventories. |
| High-resolution stills | Every advertised maximum photo size equalled its corresponding video size. A runtime query found JPEG and an empty Bayer RAW format list. A test capture negotiated 1920 × 1080 and did not reveal additional scene coverage. |
| Distortion correction and alternate aspect ratios | Neither device reported configurable geometric distortion correction. The newer dynamic aspect ratio API is omitted from the native macOS SDK. The advertised fixed-aspect modes were measured separately in the app. |
| Operating-system setup preview | The system setup mode exposes the wider field. ScreenCaptureKit can resample an authorised window as drawn by macOS, including its overlay and UI scaling. It cannot recover different sensor data from that window. Open Frame uses the direct camera stream. |
| USB or alternate driver | The hardware appeared under Apple’s ISP driver in the I/O Registry, with no corresponding USB webcam entry. The Asahi M5 support matrix lists the webcam as TBA. The Asahi ISP documentation describes firmware and sensor-specific work on earlier hardware and does not establish an additional mode on this Mac. |

[Apple CoreMediaIO stream formats](https://developer.apple.com/br/documentation/coremediaio/kcmiostreampropertyformatdescription) · [Apple maximum photo dimensions](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/maxphotodimensions) · [Apple photo output](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput) · [Apple ScreenCaptureKit](https://developer.apple.com/documentation/ScreenCaptureKit) · [Asahi M5 support](https://asahilinux.org/docs/platform/feature-support/m5/) · [Asahi camera and ISP notes](https://asahilinux.org/docs/hw/peripherals/camera/)

The built-in camera’s advertised formats are 640 × 480, 1280 × 720, 1760 × 1328, 1328 × 1760, 1552 × 1552, 1920 × 1080 and 1080 × 1920. Published frame-rate ranges were 15–30 fps for both devices. Apple’s 12 MP sensor specification alone does not tell us how much scene is sampled to produce each stream.

## Boundary of the result

I found no route to a wider live view or a Bayer/full-resolution sensor buffer through the camera paths audited on this Mac. The widest verified result is Apple’s full ultra-wide setup field, delivered through a processed 1920 × 1440 stream. The tests do not establish which physical photosites the ISP reads, what the lens covers at the sensor corners, or whether Apple firmware contains other internal modes. A calibrated optical test would be needed to quote an angle in degrees.

Direct setup framing and native minimum zoom use undocumented AVFoundation runtime controls. Open Frame checks device support, handles rejected controls, and restores changes when switching cameras, stopping capture or quitting normally. These controls may behave differently on other OS versions. The Apple setup window uses a documented launch API. Audit probes kept frames and stills in memory and logged dimensions and aggregate statistics only.

## Driver and ISP follow-up

The running kernel collection reports `com.apple.driver.AppleH16CameraInterface` 6.105. The matched I/O Registry driver personality is `isp,isp-generic-ex`, marked as an Exclave proxy in Apple’s installed driver manifest. The local device tree reports sensor identifier `0xBA`; I found no verified mapping from that identifier to this Mac’s sensor model or native pixel layout. The Apple camera daemons have private camera IOKit access entitlements. Open Frame has the standard camera entitlement.

I inspected the shipped H16 camera daemon to identify which connection variant it opens. The default and daemon-selected connection variants both returned `0xe00002c7` (`kIOReturnUnsupported`) in an ordinary terminal process and in a sandboxed, camera-authorised app. The return value establishes that these opens did not work in those contexts. It does not identify whether the driver’s routing, privilege checks or another condition caused the failure. The probe sent no driver commands and made no changes to firmware, boot policy, system software or camera permissions.

I also requested formats directly through CoreMediaIO and inspected the **delivered buffers**, including their pixel type, width, height and plane count. Its preferred-format property was unavailable. Its active-format setter returned success even for requests that never appeared in the stream. The positive control requested the advertised 640 × 480 mode and delivered 32 buffers at that size. Each test below collected 32–42 frames in approximately 1.35 seconds per camera. The last sample and reported format agreed in every trial.

| Requested format | Built-in camera delivered | Ultra-wide device delivered |
| --- | --- | --- |
| 4032 × 3024 Bayer, 16-bit versatile | 1920 × 1080 `420v` | 1920 × 1440 `420v` |
| 4032 × 3024 Bayer, 14-bit RGGB | 1920 × 1080 `420v` | 1920 × 1440 `420v` |
| 4000 × 3000 Bayer, packed 12-bit | 1920 × 1080 `420v` | 1920 × 1440 `420v` |
| 4032 × 3024 video-range YUV | 1920 × 1080 `420v` | 1920 × 1440 `420v` |
| 3840 × 2160 video-range YUV | 1920 × 1080 `420v` | 1920 × 1440 `420v` |

The 12 MP sizes are test requests, since the physical layout is unknown. All delivered frames in the table were two-plane video-range YUV. AVFoundation advertised only processed YUV and BGRA video outputs on both devices. The probes restored the selected formats and kept images in memory. [CoreMediaIO stream format properties](https://developer.apple.com/documentation/coremediaio/kcmiostreampropertyformatdescription) · [Apple’s CoreMediaIO stream model](https://developer.apple.com/videos/play/wwdc2022/10022/)

I checked alternate-driver work for a model-specific route. Asahi’s M5 webcam support entry is TBA. The Glass Windows ISP driver documents NV12 output on its hardware-verified M5 MacBook Air entry, which uses a different ISP target. Its M5 Pro bring-up material does not establish raw sensor output on Mac17,13. A “raw setfile” in that project is a calibration or configuration binary. [Asahi M5 matrix](https://asahilinux.org/docs/platform/feature-support/m5/) · [Asahi ISP architecture](https://asahilinux.org/docs/hw/peripherals/camera/) · [Glass ISP driver, reviewed revision](https://github.com/aurora-silicon/Glass/blob/4b34f849bb54866a535393be6826a74bfc60836f/drivers/AppleIsp/README.md)

These checks found no usable raw feed or wider mode through the installed macOS capture stack. The 1920 × 1440 setup view remains the widest verified output. Any proposed deeper route would need to demonstrate new image buffers from this exact ISP and firmware. A larger requested format or evidence of firmware-internal raw data alone cannot demonstrate access.
