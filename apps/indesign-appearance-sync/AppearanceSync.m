#import <AppKit/AppKit.h>

// Loaded in Adobe apps via ExtendScript. No resident helper or timer is required.
static id appearanceObserver;

static BOOL systemIsDark(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication);
    BOOL dark = value && CFGetTypeID(value) == CFStringGetTypeID() &&
        [(__bridge NSString *)value caseInsensitiveCompare:@"Dark"] == NSOrderedSame;
    if (value) CFRelease(value);
    return dark;
}

static NSString *appleScriptQuoted(NSString *value) {
    NSString *escaped = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    return [NSString stringWithFormat:@"\"%@\"", escaped];
}

static void syncAppearance(void) {
    // The child process exits after the Apple event; the target app applies its
    // own preference through its scripting interface.
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    NSString *preference;
    if ([bundleID isEqualToString:@"com.adobe.InDesign"]) {
        preference = systemIsDark()
            ? @"app.generalPreferences.uiBrightnessPreference = 0.0;"
            : @"app.generalPreferences.uiBrightnessPreference = 1.0;";
    } else if ([bundleID caseInsensitiveCompare:@"com.adobe.illustrator"] == NSOrderedSame) {
        preference = systemIsDark()
            ? @"app.preferences.setRealPreference('uiBrightness', 0.0);"
            : @"app.preferences.setRealPreference('uiBrightness', 1.0);";
    } else if ([bundleID caseInsensitiveCompare:@"com.adobe.Photoshop"] == NSOrderedSame) {
        preference = [NSString stringWithFormat:
            @"var ref = new ActionReference();"
             "ref.putProperty(charIDToTypeID('Prpr'), stringIDToTypeID('interfacePrefs'));"
             "ref.putEnumerated(charIDToTypeID('capp'), charIDToTypeID('Ordn'), charIDToTypeID('Trgt'));"
             "var d = new ActionDescriptor(); d.putReference(charIDToTypeID('null'), ref);"
             "var p = new ActionDescriptor(); p.putEnumerated(stringIDToTypeID('kuiBrightnessLevel'),"
             "stringIDToTypeID('uiBrightnessLevelEnumType'), stringIDToTypeID('%@'));"
             "d.putObject(charIDToTypeID('T   '), stringIDToTypeID('interfacePrefs'), p);"
             "executeAction(charIDToTypeID('setd'), d, DialogModes.NO);",
            systemIsDark() ? @"kPanelBrightnessDarkGray" : @"kPanelBrightnessLightGray"];
    } else {
        NSLog(@"Appearance Sync does not support host app %@", bundleID);
        return;
    }
    NSString *command = [bundleID isEqualToString:@"com.adobe.InDesign"] ? @"do script" : @"do javascript";
    NSString *source = [NSString stringWithFormat:@"tell application id %@ to %@ %@%@",
        appleScriptQuoted(bundleID), command, appleScriptQuoted(preference),
        [command isEqualToString:@"do script"] ? @" language javascript" : @""];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", source];
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) NSLog(@"Appearance Sync could not start: %@", error);
}

static void enable(void) {
    if (appearanceObserver) return;
    appearanceObserver = [[NSDistributedNotificationCenter defaultCenter]
        addObserverForName:@"AppleInterfaceThemeChangedNotification" object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *note) { syncAppearance(); }];
    syncAppearance();
}
static void disable(void) {
    if (appearanceObserver) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:appearanceObserver];
        appearanceObserver = nil;
    }
}
char *ESInitialize(void *args, long count) { enable(); return ""; }
long ESGetVersion(void) { return 1; }
void ESFreeMem(void *p) { free(p); }
void ESTerminate(void) { disable(); }

long appearanceSyncStart(void *args, long count, void *result) { enable(); return 0; }
long appearanceSyncStop(void *args, long count, void *result) { disable(); return 0; }
