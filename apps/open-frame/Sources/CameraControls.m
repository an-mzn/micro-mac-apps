#import "CameraControls.h"
#import <math.h>
#import <objc/message.h>

static double ReadZoom(AVCaptureDevice *device, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![device respondsToSelector:selector]) return NAN;
    @try {
        return ((double (*)(id, SEL))objc_msgSend)(device, selector);
    } @catch (NSException *exception) {
        return NAN;
    }
}

double OFCameraZoom(AVCaptureDevice *device) {
    return ReadZoom(device, @"videoZoomFactor");
}

double OFMinimumCameraZoom(AVCaptureDevice *device) {
    return ReadZoom(device, @"minAvailableVideoZoomFactor");
}

static BOOL SetZoom(AVCaptureDevice *device, double zoom, NSString *setter, NSString *getter) {
    SEL selector = NSSelectorFromString(setter);
    if (!isfinite(zoom) || ![device respondsToSelector:selector]) return NO;
    @try {
        if (![device lockForConfiguration:NULL]) return NO;
        @try {
            ((void (*)(id, SEL, double))objc_msgSend)(device, selector, zoom);
        } @finally {
            [device unlockForConfiguration];
        }
        return fabs(ReadZoom(device, getter) - zoom) < 0.01;
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL OFSetCameraZoom(AVCaptureDevice *device, double zoom) {
    return SetZoom(device, zoom, @"setVideoZoomFactor:", @"videoZoomFactor");
}

double OFDeskViewZoom(AVCaptureDevice *device) {
    return ReadZoom(device, @"deskViewCameraZoomFactor");
}

BOOL OFSetDeskViewZoom(AVCaptureDevice *device, double zoom) {
    return SetZoom(device, zoom, @"setDeskViewCameraZoomFactor:", @"deskViewCameraZoomFactor");
}

NSInteger OFDeskViewMode(AVCaptureDevice *device) {
    SEL selector = NSSelectorFromString(@"deskViewCameraMode");
    if (![device respondsToSelector:selector]) return -1;
    @try {
        return ((NSInteger (*)(id, SEL))objc_msgSend)(device, selector);
    } @catch (NSException *exception) {
        return -1;
    }
}

BOOL OFSupportsDeskViewMode(AVCaptureDevice *device, NSInteger mode) {
    SEL selector = NSSelectorFromString(@"isDeskViewCameraModeSupported:");
    if (![device respondsToSelector:selector]) return NO;
    @try {
        return ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)(device, selector, mode);
    } @catch (NSException *exception) {
        return NO;
    }
}

BOOL OFSetDeskViewMode(AVCaptureDevice *device, NSInteger mode) {
    SEL selector = NSSelectorFromString(@"setDeskViewCameraMode:");
    if (!OFSupportsDeskViewMode(device, mode) || ![device respondsToSelector:selector]) return NO;
    @try {
        if (![device lockForConfiguration:NULL]) return NO;
        @try {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(device, selector, mode);
        } @finally {
            [device unlockForConfiguration];
        }
        return OFDeskViewMode(device) == mode;
    } @catch (NSException *exception) {
        return NO;
    }
}
