#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN
// Native macOS omits these controls from its public SDK. Probe them at runtime.
double OFCameraZoom(AVCaptureDevice *device);
double OFMinimumCameraZoom(AVCaptureDevice *device);
BOOL OFSetCameraZoom(AVCaptureDevice *device, double zoom);
double OFDeskViewZoom(AVCaptureDevice *device);
BOOL OFSetDeskViewZoom(AVCaptureDevice *device, double zoom);
NSInteger OFDeskViewMode(AVCaptureDevice *device);
BOOL OFSupportsDeskViewMode(AVCaptureDevice *device, NSInteger mode);
BOOL OFSetDeskViewMode(AVCaptureDevice *device, NSInteger mode);
NS_ASSUME_NONNULL_END
