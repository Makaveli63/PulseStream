// SPDX-License-Identifier: AGPL-3.0-only
//
// iOS side of PulseStream: video texture (VideoToolbox frames, zero copy),
// game controllers (GameController: DualSense, DualShock 4, Xbox, Backbone,
// Kishi...), rumble (CoreHaptics), screen wake lock, network type.
// Session control goes through dart:ffi (DynamicLibrary.process()).

#import <Security/Security.h>
#import "PlaybridgeCorePlugin.h"
#import "PBFrameGen.h"
#import <os/lock.h>

#import <AVFoundation/AVFoundation.h>
#import <CoreHaptics/CoreHaptics.h>
#import <CoreImage/CoreImage.h>
#import <CoreMotion/CoreMotion.h>
#import <Photos/Photos.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <GameController/GameController.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <UIKit/UIKit.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>

#include "pb_core.h"
#include <dlfcn.h>

// The native core is force-loaded into the app executable, where dart:ffi
// finds it (DynamicLibrary.process()). With use_frameworks! this plugin is a
// separate framework that would otherwise link its own copy of the core:
// the session would then run in one copy while the plugin reads frames and
// pushes controller input into another (black picture, dead controllers).
// Resolve every core function at runtime, exactly like dart:ffi does.
#define PB_SYM(ret, name, params, args) \
  static ret pbx_##name params { \
    static ret(*fn) params = NULL; \
    if (!fn) fn = (ret(*) params)dlsym(RTLD_DEFAULT, #name); \
    if (!fn) return (ret)0; \
    return fn args; \
  }
#define PB_SYM_VOID(name, params, args) \
  static void pbx_##name params { \
    static void(*fn) params = NULL; \
    if (!fn) fn = (void(*) params)dlsym(RTLD_DEFAULT, #name); \
    if (fn) fn args; \
  }
PB_SYM(void *, pb_video_copy_pixel_buffer, (void), ())
PB_SYM(int32_t, pb_video_advance, (void), ())
PB_SYM_VOID(pb_video_set_frame_listener, (PBFrameListener l, void *u), (l, u))
PB_SYM_VOID(pb_input_set_state,
            (int32_t s, uint32_t b, uint8_t l2, uint8_t r2, int16_t lx, int16_t ly, int16_t rx, int16_t ry),
            (s, b, l2, r2, lx, ly, rx, ry))
PB_SYM_VOID(pb_input_motion, (float a, float b, float c, float d, float e, float f), (a, b, c, d, e, f))
PB_SYM_VOID(pb_input_phone_motion, (float a, float b, float c, float d, float e, float f), (a, b, c, d, e, f))

// Same bit values as ChiakiControllerButton
enum {
  PBCross = 1 << 0, PBMoon = 1 << 1, PBBox = 1 << 2, PBPyramid = 1 << 3,
  PBLeft = 1 << 4, PBRight = 1 << 5, PBUp = 1 << 6, PBDown = 1 << 7,
  PBL1 = 1 << 8, PBR1 = 1 << 9, PBL3 = 1 << 10, PBR3 = 1 << 11,
  PBOptions = 1 << 12, PBShare = 1 << 13, PBTouchpad = 1 << 14, PBPS = 1 << 15,
  PBAnalogL2 = 1 << 16, PBAnalogR2 = 1 << 17,
};

// ---------------------------------------------------------------------------

@interface PBVideoTexture : NSObject <FlutterTexture>
@end

// Frame generation: an in-between frame shown instead of the decoder's
// latest for one refresh (read by Flutter's raster thread).
static os_unfair_lock g_override_lock = OS_UNFAIR_LOCK_INIT;
static CVPixelBufferRef g_override = NULL;

static void PBSetOverride(CVPixelBufferRef pb) {
  if (pb) CVPixelBufferRetain(pb);
  os_unfair_lock_lock(&g_override_lock);
  CVPixelBufferRef old = g_override;
  g_override = pb;
  os_unfair_lock_unlock(&g_override_lock);
  if (old) CVPixelBufferRelease(old);
}

@implementation PBVideoTexture
- (CVPixelBufferRef _Nullable)copyPixelBuffer {
  os_unfair_lock_lock(&g_override_lock);
  CVPixelBufferRef o = g_override ? CVPixelBufferRetain(g_override) : NULL;
  os_unfair_lock_unlock(&g_override_lock);
  if (o) return o;
  return (CVPixelBufferRef)pbx_pb_video_copy_pixel_buffer();
}
@end

// ---------------------------------------------------------------------------

@interface PlaybridgeCorePlugin ()
@property(nonatomic, weak) NSObject<FlutterTextureRegistry> *textures;
@property(nonatomic, strong) PBVideoTexture *texture;
@property(nonatomic) int64_t textureId;
@property(nonatomic, strong) CADisplayLink *pacer;
@property(nonatomic) BOOL frameGenWanted;
@property(nonatomic) BOOL frameGenLive;
@property(nonatomic, strong) PBFrameGen *frameGen;
@property(nonatomic) CVPixelBufferRef fgPrev;
@property(nonatomic) BOOL fgShowCurrentNext;
@property(nonatomic) BOOL capture;
@property(nonatomic) BOOL swapConfirm;
@property(nonatomic, strong) CMMotionManager *motion;
@property(nonatomic, strong) NSMutableDictionary<id, CHHapticEngine *> *engines API_AVAILABLE(ios(14.0));
@property(nonatomic, strong) NSMutableDictionary<id, id<CHHapticAdvancedPatternPlayer>> *players
    API_AVAILABLE(ios(14.0));
@end

static void PBOnFrame(void *user) {
  PlaybridgeCorePlugin *plugin = (__bridge PlaybridgeCorePlugin *)user;
  NSObject<FlutterTextureRegistry> *textures = plugin.textures;
  int64_t tid = plugin.textureId;
  if (!textures || tid < 0) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    [textures textureFrameAvailable:tid];
  });
}

@implementation PlaybridgeCorePlugin

// App groups shared with the home-screen widget. Sideloading tools rename
// them (e.g. group.com.pulsestream.app.TEAMID): read the real ones from the
// provisioning profile embedded by the signer, plus names derived from the
// (also renamed) bundle id.
// Last resort when the signer shares nothing between the app and the widget
// (Sideloadly: no app group, no common keychain group): while the app runs,
// it answers the widget on 127.0.0.1:47591 with the widget data as JSON;
// the widget keeps a copy for when the app is closed.
static int gWidgetSock = -1;
static NSData *gWidgetJSON;

static void PBWidgetServe(void) {
  if (gWidgetSock >= 0) return;
  int s = socket(AF_INET, SOCK_STREAM, 0);
  if (s < 0) return;
  int one = 1;
  setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
  setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
  struct sockaddr_in a = {0};
  a.sin_len = sizeof(a);
  a.sin_family = AF_INET;
  a.sin_port = htons(47591);
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(s, (struct sockaddr *)&a, sizeof(a)) != 0 || listen(s, 4) != 0) {
    close(s);
    return;
  }
  gWidgetSock = s;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    for (;;) {
      int c = accept(s, NULL, NULL);
      if (c < 0) {
        if (errno == EINTR || errno == ECONNABORTED) continue;
        break;  // socket reclaimed while suspended: restarted on next save
      }
      int on = 1;
      setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
      struct timeval tv = {1, 0};
      setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
      char buf[2048];
      recv(c, buf, sizeof(buf), 0);
      NSData *body = gWidgetJSON ?: [NSData dataWithBytes:"{}" length:2];
      NSString *head = [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                                                  (unsigned long)body.length];
      NSMutableData *out = [[head dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
      [out appendData:body];
      send(c, out.bytes, out.length, 0);
      close(c);
    }
    close(s);
    gWidgetSock = -1;
  });
}

// Entitlements of the provisioning profile the signer embedded.
+ (NSDictionary *)profile {
  NSString *path = [[NSBundle mainBundle] pathForResource:@"embedded" ofType:@"mobileprovision"];
  NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
  if (!data) return nil;
  NSString *text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
  NSRange start = [text rangeOfString:@"<?xml"];
  NSRange end = [text rangeOfString:@"</plist>"];
  if (start.location == NSNotFound || end.location == NSNotFound || end.location <= start.location) return nil;
  NSString *xml = [text substringWithRange:NSMakeRange(start.location, NSMaxRange(end) - start.location)];
  return [NSPropertyListSerialization propertyListWithData:[xml dataUsingEncoding:NSISOLatin1StringEncoding]
                                                   options:0 format:nil error:nil];
}

// Keychain groups the app and the widget can both use when the signer gave
// no app group: a wildcard team group (TEAMID.*) allows any TEAMID.x.
+ (NSArray<NSString *> *)keychainGroups {
  NSMutableArray<NSString *> *out = [NSMutableArray array];
  NSDictionary *p = [self profile];
  NSString *team = [p[@"ApplicationIdentifierPrefix"] firstObject] ?: [p[@"TeamIdentifier"] firstObject];
  for (id g in p[@"Entitlements"][@"keychain-access-groups"] ?: @[]) {
    if (![g isKindOfClass:[NSString class]]) continue;
    NSString *s = g;
    if ([s hasSuffix:@"*"]) s = [[s substringToIndex:s.length - 1] stringByAppendingString:@"com.pulsestream.shared"];
    if (![out containsObject:s]) [out addObject:s];
  }
  if (team) {
    NSString *s = [team stringByAppendingString:@".com.pulsestream.shared"];
    if (![out containsObject:s]) [out insertObject:s atIndex:0];
  }
  return out;
}

+ (NSArray<NSString *> *)appGroups {
  NSMutableArray<NSString *> *out = [NSMutableArray array];
  NSString *path = [[NSBundle mainBundle] pathForResource:@"embedded" ofType:@"mobileprovision"];
  NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
  if (data) {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    NSRange start = [text rangeOfString:@"<?xml"];
    NSRange end = [text rangeOfString:@"</plist>"];
    if (start.location != NSNotFound && end.location != NSNotFound && end.location > start.location) {
      NSString *xml = [text substringWithRange:NSMakeRange(start.location, NSMaxRange(end) - start.location)];
      NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:[xml dataUsingEncoding:NSISOLatin1StringEncoding]
                                                                      options:0 format:nil error:nil];
      NSArray *groups = plist[@"Entitlements"][@"com.apple.security.application-groups"];
      for (id g in groups) {
        if ([g isKindOfClass:[NSString class]] && ![out containsObject:g]) {
          if ([g containsString:@"pulsestream"]) [out insertObject:g atIndex:0];
          else [out addObject:g];
        }
      }
    }
  }
  NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"com.pulsestream.app";
  for (NSString *g in @[ [@"group." stringByAppendingString:bid], @"group.com.pulsestream.app" ]) {
    if (![out containsObject:g]) [out addObject:g];
  }
  return out;
}

+ (NSString *)appGroupId {
  for (NSString *g in [self appGroups]) {
    if ([[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g]) return g;
  }
  return [self appGroups].firstObject;
}

// Writes the widget data into every group this app may share with the
// widget; returns what happened, for the in-app log.
+ (NSString *)widgetSave:(NSDictionary *)values {
  NSMutableArray *report = [NSMutableArray array];
  for (NSString *g in [self appGroups]) {
    BOOL ok = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g] != nil;
    if (ok) {
      NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:g];
      for (NSString *k in values) {
        id v = values[k];
        if ([v isKindOfClass:[NSString class]]) [d setObject:v forKey:k];
      }
      [d setObject:[NSDate date] forKey:@"updated"];
      [d synchronize];
    }
    [report addObject:[NSString stringWithFormat:@"%@ %@", g, ok ? @"OK" : @"refusé"]];
  }
  NSData *json = [NSJSONSerialization dataWithJSONObject:values options:0 error:nil];
  gWidgetJSON = json;
  PBWidgetServe();
  [report addObject:gWidgetSock >= 0 ? @"local OK" : @"local refusé"];
  for (NSString *kg in [self keychainGroups]) {
    NSDictionary *q = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                        (__bridge id)kSecAttrService: @"PulseStreamWidget",
                        (__bridge id)kSecAttrAccount: @"data",
                        (__bridge id)kSecAttrAccessGroup: kg};
    SecItemDelete((__bridge CFDictionaryRef)q);
    NSMutableDictionary *add = [q mutableCopy];
    add[(__bridge id)kSecValueData] = json;
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    [report addObject:[NSString stringWithFormat:@"trousseau %@ %@", kg, st == errSecSuccess ? @"OK" : [NSString stringWithFormat:@"refusé (%d)", (int)st]]];
  }
  return [report componentsJoinedByString:@", "];
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"playbridge_core"
                                                              binaryMessenger:[registrar messenger]];
  PlaybridgeCorePlugin *instance = [[PlaybridgeCorePlugin alloc] init];
  // the local widget server dies while the app is suspended: reopen it
  [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                     queue:nil usingBlock:^(NSNotification *n) {
                                                       if (gWidgetJSON) PBWidgetServe();
                                                     }];
  // stay awake a little after leaving, so the widget can still ask
  [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil
                                                     queue:nil usingBlock:^(NSNotification *n) {
    if (!gWidgetJSON) return;
    UIApplication *app = [UIApplication sharedApplication];
    __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
    task = [app beginBackgroundTaskWithName:@"widget" expirationHandler:^{
      [app endBackgroundTask:task];
      task = UIBackgroundTaskInvalid;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (task != UIBackgroundTaskInvalid) {
        [app endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
      }
    });
  }];
  instance.textures = [registrar textures];
  instance.textureId = -1;
  [registrar addMethodCallDelegate:instance channel:channel];
  [instance startControllerWatch];
}

// Frame pacing: one decoded frame per screen refresh (like a console on a TV).
- (void)pacerTick:(CADisplayLink *)link {
  if (self.textureId < 0) return;
  if (!self.frameGenLive) {
    if (pbx_pb_video_advance()) [self.textures textureFrameAvailable:self.textureId];
    return;
  }
  // 120 Hz: the generated frame, then the real one on the next refresh
  if (self.fgShowCurrentNext) {
    self.fgShowCurrentNext = NO;
    PBSetOverride(NULL);
    [self.textures textureFrameAvailable:self.textureId];
    return;
  }
  if (!pbx_pb_video_advance()) return;
  CVPixelBufferRef cur = (CVPixelBufferRef)pbx_pb_video_copy_pixel_buffer();
  if (!cur) return;
  CVPixelBufferRef mid = self.fgPrev ? [self.frameGen newMidFrom:self.fgPrev to:cur] : NULL;
  if (self.fgPrev) CVPixelBufferRelease(self.fgPrev);
  self.fgPrev = cur;
  if (mid) {
    PBSetOverride(mid);
    CVPixelBufferRelease(mid);
    self.fgShowCurrentNext = YES;
  }
  [self.textures textureFrameAvailable:self.textureId];
}

- (void)resetFrameGen {
  PBSetOverride(NULL);
  if (self.fgPrev) CVPixelBufferRelease(self.fgPrev);
  self.fgPrev = NULL;
  self.fgShowCurrentNext = NO;
}

- (void)startPacer {
  [self.pacer invalidate];
  self.pacer = [CADisplayLink displayLinkWithTarget:self selector:@selector(pacerTick:)];
  [self resetFrameGen];
  // frame generation needs a 120 Hz (ProMotion) screen
  self.frameGenLive = NO;
  if (self.frameGenWanted && UIScreen.mainScreen.maximumFramesPerSecond >= 110) {
    if (!self.frameGen) self.frameGen = [[PBFrameGen alloc] init];
    self.frameGenLive = self.frameGen != nil;
  }
  if (@available(iOS 15.0, *)) {
    // the stream is 60 fps: ProMotion screens tick at 60 too (even spacing),
    // or at 120 with the generated frames in between
    float hz = self.frameGenLive ? 120 : 60;
    self.pacer.preferredFrameRateRange = CAFrameRateRangeMake(hz, hz, hz);
  } else {
    self.pacer.preferredFramesPerSecond = 60;
  }
  [self.pacer addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)disposeVideo {
  [self.pacer invalidate];
  self.pacer = nil;
  [self resetFrameGen];
  pbx_pb_video_set_frame_listener(NULL, NULL);
  if (self.textureId >= 0) [self.textures unregisterTexture:self.textureId];
  self.textureId = -1;
  self.texture = nil;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  NSString *m = call.method;
  if ([m isEqualToString:@"createVideoTexture"]) {
    [self disposeVideo];
    self.texture = [[PBVideoTexture alloc] init];
    self.textureId = [self.textures registerTexture:self.texture];
    pbx_pb_video_set_frame_listener(PBOnFrame, (__bridge void *)self);
    [self startPacer];
    result(@(self.textureId));
  } else if ([m isEqualToString:@"disposeVideoTexture"]) {
    [self disposeVideo];
    result(nil);
  } else if ([m isEqualToString:@"setKeepScreenOn"]) {
    [UIApplication sharedApplication].idleTimerDisabled = [call.arguments boolValue];
    result(nil);
  } else if ([m isEqualToString:@"setGamepadCapture"]) {
    self.capture = [call.arguments boolValue];
    if (!self.capture) pbx_pb_input_set_state(PB_INPUT_SOURCE_PLATFORM, 0, 0, 0, 0, 0, 0, 0);
    result(nil);
  } else if ([m isEqualToString:@"setSwapConfirm"]) {
    self.swapConfirm = [call.arguments boolValue];
    result(nil);
  } else if ([m isEqualToString:@"connectedGamepads"]) {
    NSMutableArray *names = [NSMutableArray array];
    for (GCController *c in [GCController controllers]) {
      if (c.extendedGamepad) [names addObject:c.vendorName ?: @"Manette"];
    }
    result(names);
  } else if ([m isEqualToString:@"rumble"]) {
    NSDictionary *args = call.arguments;
    if (@available(iOS 14.0, *)) {
      [self rumbleLeft:[args[@"left"] intValue]
                 right:[args[@"right"] intValue]
                 phone:[args[@"phone"] boolValue]];
    }
    result(nil);
  } else if ([m isEqualToString:@"triggers"]) {
    NSDictionary *args = call.arguments;
    FlutterStandardTypedData *l = args[@"left"], *r = args[@"right"];
    [self triggersLeft:[args[@"type_left"] intValue]
                  data:l.data
                 right:[args[@"type_right"] intValue]
                  data:r.data];
    result(nil);
  } else if ([m isEqualToString:@"appGroupId"]) {
    result([PlaybridgeCorePlugin appGroupId]);
  } else if ([m isEqualToString:@"setAppIcon"]) {
    // Alternate icons from the asset catalog (AppIconDark, AppIconSunset).
    NSString *v = [call.arguments isKindOfClass:[NSString class]] ? call.arguments : @"light";
    NSString *name = [v isEqualToString:@"dark"] ? @"AppIconDark" : ([v isEqualToString:@"sunset"] ? @"AppIconSunset" : nil);
    UIApplication *app = UIApplication.sharedApplication;
    if (!app.supportsAlternateIcons) {
      result(@NO);
    } else if ((name == nil && app.alternateIconName == nil) || [name isEqualToString:app.alternateIconName]) {
      result(@YES);
    } else {
      [app setAlternateIconName:name completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ result(@(error == nil)); });
      }];
    }
  } else if ([m isEqualToString:@"widgetSave"]) {
    result([PlaybridgeCorePlugin widgetSave:call.arguments]);
  } else if ([m isEqualToString:@"networkInfo"]) {
    result([self networkInfo]);
  } else if ([m isEqualToString:@"setGyroSensor"]) {
    [self setGyro:[call.arguments boolValue]];
    result(nil);
  } else if ([m isEqualToString:@"screenshot"]) {
    [self screenshot:result];
  } else if ([m isEqualToString:@"setFrameGeneration"]) {
    self.frameGenWanted = [call.arguments boolValue];
    NSInteger hz = UIScreen.mainScreen.maximumFramesPerSecond;
    if (self.pacer) [self startPacer]; // applies to the running stream too
    if (!self.frameGenWanted) {
      result(nil);
    } else if (hz < 110) {
      result([NSString stringWithFormat:@"Génération d'images : écran %ld Hz, il faut un écran 120 Hz (ProMotion)", (long)hz]);
    } else {
      if (!self.frameGen) self.frameGen = [[PBFrameGen alloc] init];
      result(self.frameGen ? @"Génération d'images : 60 → 120 i/s (écran 120 Hz)"
                           : @"Génération d'images indisponible (Metal)");
    }
  } else if ([m isEqualToString:@"setAudioMode"]) {
    // Spatial Audio (AirPods / Beats, head tracking) needs the Playback
    // category: the microphone (play-and-record) turns it off.
    NSDictionary *a = call.arguments;
    BOOL spatial = [a[@"spatial"] boolValue], mic = [a[@"mic"] boolValue];
    AVAudioSession *s = [AVAudioSession sharedInstance];
    NSError *err = nil;
    BOOL ok;
    if (spatial && !mic) {
      ok = [s setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback options:0 error:&err];
      if (@available(iOS 15.0, *)) [s setSupportsMultichannelContent:YES error:nil];
    } else {
      ok = [s setCategory:AVAudioSessionCategoryPlayAndRecord
                      mode:AVAudioSessionModeDefault
                   options:AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth |
                           AVAudioSessionCategoryOptionAllowBluetoothA2DP
                     error:&err];
    }
    [s setActive:YES error:nil];
    BOOL spatialOn = NO;
    NSString *route = @"";
    for (AVAudioSessionPortDescription *p in s.currentRoute.outputs) {
      route = p.portName ?: @"";
      if (@available(iOS 15.0, *)) {
        if (p.spatialAudioEnabled) spatialOn = YES;
      }
    }
    result(@{@"ok" : @(ok), @"spatial" : @(spatialOn), @"route" : route,
             @"error" : err ? err.localizedDescription : @""});
  } else if ([m isEqualToString:@"requestMicrophone"]) {
    [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
      dispatch_async(dispatch_get_main_queue(), ^{ result(@(granted)); });
    }];
  } else if ([m isEqualToString:@"setFullscreen"]) {
    result(nil);
  } else {
    result(FlutterMethodNotImplemented);
  }
}

// ------------------------------------------------------------- controllers

- (void)startControllerWatch {
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(controllerConnected:)
                                               name:GCControllerDidConnectNotification
                                             object:nil];
  for (GCController *c in [GCController controllers]) [self setupController:c];
  [GCController startWirelessControllerDiscoveryWithCompletionHandler:nil];
}

- (void)controllerConnected:(NSNotification *)note {
  [self setupController:note.object];
}

- (void)setupController:(GCController *)controller {
  GCExtendedGamepad *pad = controller.extendedGamepad;
  if (!pad) return;
  __weak PlaybridgeCorePlugin *weakSelf = self;
  pad.valueChangedHandler = ^(GCExtendedGamepad *gp, GCControllerElement *element) {
    [weakSelf pushGamepad:gp];
  };
  GCMotion *motion = controller.motion;
  if (motion) {
    if (@available(iOS 14.0, *)) {
      if (motion.sensorsRequireManualActivation) motion.sensorsActive = YES;
    }
    motion.valueChangedHandler = ^(GCMotion *mo) {
      if (!weakSelf.capture) return;
      GCRotationRate r = mo.rotationRate;
      GCAcceleration g = mo.gravity, u = mo.userAcceleration;
      pbx_pb_input_motion((float)r.x, (float)r.y, (float)r.z, (float)(g.x + u.x), (float)(g.y + u.y),
                      (float)(g.z + u.z));
    };
  }
}

static int16_t PBAxis(float v) {
  float c = v < -1 ? -1 : (v > 1 ? 1 : v);
  return (int16_t)(c * 32767.0f);
}

- (void)pushGamepad:(GCExtendedGamepad *)gp {
  if (!self.capture) return;
  uint32_t b = 0;
  BOOL swap = self.swapConfirm;
  if (gp.buttonA.pressed) b |= swap ? PBMoon : PBCross;
  if (gp.buttonB.pressed) b |= swap ? PBCross : PBMoon;
  if (gp.buttonX.pressed) b |= PBBox;
  if (gp.buttonY.pressed) b |= PBPyramid;
  if (gp.dpad.left.pressed) b |= PBLeft;
  if (gp.dpad.right.pressed) b |= PBRight;
  if (gp.dpad.up.pressed) b |= PBUp;
  if (gp.dpad.down.pressed) b |= PBDown;
  if (gp.leftShoulder.pressed) b |= PBL1;
  if (gp.rightShoulder.pressed) b |= PBR1;
  if (gp.leftThumbstickButton.pressed) b |= PBL3;
  if (gp.rightThumbstickButton.pressed) b |= PBR3;
  if (gp.buttonMenu.pressed) b |= PBOptions;
  if (gp.buttonOptions.pressed) b |= PBShare;
  if (gp.buttonHome.pressed) b |= PBPS;
  if (@available(iOS 14.0, *)) {
    if ([gp isKindOfClass:[GCDualShockGamepad class]] && ((GCDualShockGamepad *)gp).touchpadButton.pressed)
      b |= PBTouchpad;
  }
  if (@available(iOS 14.5, *)) {
    if ([gp isKindOfClass:[GCDualSenseGamepad class]] && ((GCDualSenseGamepad *)gp).touchpadButton.pressed)
      b |= PBTouchpad;
  }
  uint8_t l2 = (uint8_t)(gp.leftTrigger.value * 255.0f);
  uint8_t r2 = (uint8_t)(gp.rightTrigger.value * 255.0f);
  if (l2) b |= PBAnalogL2;
  if (r2) b |= PBAnalogR2;
  // GameController: up is +1; PlayStation: up is negative
  pbx_pb_input_set_state(PB_INPUT_SOURCE_PLATFORM, b, l2, r2, PBAxis(gp.leftThumbstick.xAxis.value),
                     PBAxis(-gp.leftThumbstick.yAxis.value), PBAxis(gp.rightThumbstick.xAxis.value),
                     PBAxis(-gp.rightThumbstick.yAxis.value));
}

// One long continuous haptic per engine whose strength is changed live with
// a dynamic parameter: console rumble and DualSense haptics arrive up to ~30
// times a second, restarting the engine each time would stutter.
- (void)hapticKey:(id)key engine:(CHHapticEngine *(^)(void))make intensity:(float)intensity
    API_AVAILABLE(ios(14.0)) {
  if (!self.engines) self.engines = [NSMutableDictionary dictionary];
  if (!self.players) self.players = [NSMutableDictionary dictionary];
  CHHapticEngine *engine = self.engines[key];
  if (!engine) {
    if (intensity <= 0.01f) return;
    engine = make();
    if (!engine) return;
    engine.playsHapticsOnly = YES;
    __weak PlaybridgeCorePlugin *weakSelf = self;
    id k = key;
    engine.resetHandler = ^{
      // the system reclaimed the engine (app in background…): rebuild lazily
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.engines removeObjectForKey:k];
        [weakSelf.players removeObjectForKey:k];
      });
    };
    if (![engine startAndReturnError:nil]) return;
    self.engines[key] = engine;
  }
  id<CHHapticAdvancedPatternPlayer> player = self.players[key];
  if (intensity <= 0.01f) {
    if (player) [player stopAtTime:CHHapticTimeImmediate error:nil];
    [self.players removeObjectForKey:key];
    return;
  }
  if (!player) {
    CHHapticEventParameter *full =
        [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:1.0f];
    CHHapticEventParameter *sharp =
        [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticSharpness value:0.3f];
    CHHapticEvent *ev = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticContinuous
                                                      parameters:@[ full, sharp ]
                                                    relativeTime:0
                                                        duration:30.0];
    CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[ ev ] parameters:@[] error:nil];
    if (!pattern) return;
    player = [engine createAdvancedPlayerWithPattern:pattern error:nil];
    if (!player) return;
    player.loopEnabled = YES;
    [player startAtTime:CHHapticTimeImmediate error:nil];
    self.players[key] = player;
  }
  CHHapticDynamicParameter *p =
      [[CHHapticDynamicParameter alloc] initWithParameterID:CHHapticDynamicParameterIDHapticIntensityControl
                                                     value:intensity
                                              relativeTime:0];
  [player sendParameters:@[ p ] atTime:CHHapticTimeImmediate error:nil];
}

- (void)rumbleLeft:(int)left right:(int)right phone:(BOOL)phone API_AVAILABLE(ios(14.0)) {
  float intensity = MAX(left, right) / 255.0f;
  BOOL padVibrated = NO;
  for (GCController *c in [GCController controllers]) {
    GCDeviceHaptics *haptics = c.haptics;
    if (!haptics) continue;
    padVibrated = YES;
    @try {
    [self hapticKey:[NSValue valueWithNonretainedObject:c]
             engine:^CHHapticEngine * {
               return [haptics createEngineWithLocality:GCHapticsLocalityDefault];
             }
          intensity:intensity];
    } @catch (NSException *e) {
      NSLog(@"PulseStream: controller rumble ignored (%@)", e.reason);
    }
  }
  // touch controls: the phone itself vibrates (like a controller would)
  BOOL phoneOn = phone && !padVibrated && CHHapticEngine.capabilitiesForHardware.supportsHaptics;
  [self hapticKey:@"phone"
           engine:^CHHapticEngine * {
             return [[CHHapticEngine alloc] initAndReturnError:nil];
           }
        intensity:phoneOn ? intensity * 0.8f : 0.0f];
}

// ------------------------------------------------------------ adaptive triggers

static float PBClamp01(float v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

static float PBZoneStrength(const uint8_t *d, int zone) {
  uint32_t packed = (uint32_t)d[2] | ((uint32_t)d[3] << 8) | ((uint32_t)d[4] << 16) | ((uint32_t)d[5] << 24);
  return (((packed >> (3 * zone)) & 7) + 1) / 8.0f;
}

// Maps a PS5 trigger effect (type + 10 parameter bytes, as sent by the
// console) to the closest GameController adaptive-trigger mode.
- (void)applyTrigger:(GCDualSenseAdaptiveTrigger *)t type:(int)type data:(NSData *)data API_AVAILABLE(ios(14.5)) {
  uint8_t d[10] = {0};
  [data getBytes:d length:MIN(data.length, sizeof(d))];
  uint16_t zones = (uint16_t)(d[0] | (d[1] << 8));
  int first = -1, last = -1;
  for (int i = 0; i < 10; i++) {
    if (zones & (1 << i)) {
      if (first < 0) first = i;
      last = i;
    }
  }
  switch (type) {
    case 0x01:  // simple resistance: start, force
      [t setModeFeedbackWithStartPosition:PBClamp01(d[0] / 255.0f) resistiveStrength:PBClamp01(d[1] / 255.0f)];
      break;
    case 0x02:  // simple section: start, end
      if (d[1] > d[0]) [t setModeWeaponWithStartPosition:d[0] / 255.0f endPosition:d[1] / 255.0f resistiveStrength:0.6f];
      else [t setModeFeedbackWithStartPosition:PBClamp01(d[0] / 255.0f) resistiveStrength:0.6f];
      break;
    case 0x06:  // simple vibration: frequency, amplitude, start
      [t setModeVibrationWithStartPosition:PBClamp01(d[2] / 255.0f) amplitude:PBClamp01(d[1] / 255.0f) frequency:PBClamp01(d[0] / 255.0f)];
      break;
    case 0x21:  // feedback: per-zone strengths
      if (first < 0) {
        [t setModeOff];
      } else if (@available(iOS 15.0, *)) {
        GCDualSenseAdaptiveTriggerPositionalResistiveStrengths s = {{0}};
        float cur = 0;
        for (int i = 0; i < GCDualSenseAdaptiveTriggerDiscretePositionCount && i < 10; i++) {
          if (zones & (1 << i)) cur = PBZoneStrength(d, i);
          s.values[i] = cur;
        }
        [t setModeFeedbackWithResistiveStrengths:s];
      } else {
        [t setModeFeedbackWithStartPosition:PBClamp01(first / 9.0f) resistiveStrength:PBZoneStrength(d, first)];
      }
      break;
    case 0x25:  // weapon: start zone, end zone, strength
      if (first < 0) {
        [t setModeOff];
      } else {
        float start = PBClamp01(first / 9.0f), end = PBClamp01((last > first ? last : first + 1) / 9.0f);
        if (end <= start) start = MAX(0.0f, end - 0.1f);
        [t setModeWeaponWithStartPosition:start endPosition:end resistiveStrength:((d[2] & 7) + 1) / 8.0f];
      }
      break;
    case 0x26:  // vibration: zones, amplitudes, frequency
      if (first < 0) {
        [t setModeOff];
      } else {
        [t setModeVibrationWithStartPosition:PBClamp01(first / 9.0f)
                                   amplitude:PBZoneStrength(d, first)
                                   frequency:PBClamp01(d[8] / 40.0f)];
      }
      break;
    default:  // 0x05 off and unknown effects
      [t setModeOff];
      break;
  }
}

- (void)triggersLeft:(int)typeL data:(NSData *)l right:(int)typeR data:(NSData *)r {
  if (@available(iOS 14.5, *)) {
    for (GCController *c in [GCController controllers]) {
      if (![c.physicalInputProfile isKindOfClass:[GCDualSenseGamepad class]]) continue;
      GCDualSenseGamepad *ds = (GCDualSenseGamepad *)c.physicalInputProfile;
      // GameController throws on out-of-range positions: never let a game's
      // trigger effect take the app down.
      @try {
        [self applyTrigger:ds.leftTrigger type:typeL data:l];
        [self applyTrigger:ds.rightTrigger type:typeR data:r];
      } @catch (NSException *e) {
        NSLog(@"PulseStream: trigger effect ignored (%@)", e.reason);
      }
    }
  }
}

// ------------------------------------------------------------ gyro aiming

- (void)setGyro:(BOOL)on {
  if (!self.motion) self.motion = [[CMMotionManager alloc] init];
  [self.motion stopDeviceMotionUpdates];
  if (!on || !self.motion.deviceMotionAvailable) return;
  self.motion.deviceMotionUpdateInterval = 1.0 / 120.0;
  [self.motion startDeviceMotionUpdatesToQueue:[NSOperationQueue mainQueue]
                                   withHandler:^(CMDeviceMotion *m, NSError *error) {
    if (!m) return;
    UIInterfaceOrientation o = UIInterfaceOrientationLandscapeRight;
    if (@available(iOS 13.0, *)) {
      for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
          o = ((UIWindowScene *)scene).interfaceOrientation;
          break;
        }
      }
    }
    // CoreMotion gravity points to the ground: negate to get the reaction
    double g[3] = {m.rotationRate.x, m.rotationRate.y, m.rotationRate.z};
    double a[3] = {-(m.gravity.x + m.userAcceleration.x), -(m.gravity.y + m.userAcceleration.y),
                   -(m.gravity.z + m.userAcceleration.z)};
    double gs[3], as[3];
    // device axes -> screen axes (landscape right = top of the phone on the left)
    switch (o) {
      case UIInterfaceOrientationLandscapeRight:
        gs[0] = -g[1]; gs[1] = g[0]; as[0] = -a[1]; as[1] = a[0]; break;
      case UIInterfaceOrientationLandscapeLeft:
        gs[0] = g[1]; gs[1] = -g[0]; as[0] = a[1]; as[1] = -a[0]; break;
      case UIInterfaceOrientationPortraitUpsideDown:
        gs[0] = -g[0]; gs[1] = -g[1]; as[0] = -a[0]; as[1] = -a[1]; break;
      default:
        gs[0] = g[0]; gs[1] = g[1]; as[0] = a[0]; as[1] = a[1]; break;
    }
    gs[2] = g[2];
    as[2] = a[2];
    pbx_pb_input_phone_motion((float)gs[0], (float)gs[1], (float)gs[2], (float)as[0], (float)as[1], (float)as[2]);
  }];
}

// ------------------------------------------------------------- screenshot

- (void)screenshot:(FlutterResult)result {
  CVPixelBufferRef pb = (CVPixelBufferRef)pbx_pb_video_copy_pixel_buffer();
  if (!pb) {
    result(nil);
    return;
  }
  CIImage *ci = [CIImage imageWithCVPixelBuffer:pb];
  CIContext *ctx = [CIContext contextWithOptions:nil];
  CGImageRef cg = [ctx createCGImage:ci fromRect:ci.extent];
  CVPixelBufferRelease(pb);
  if (!cg) {
    result(nil);
    return;
  }
  UIImage *image = [UIImage imageWithCGImage:cg];
  CGImageRelease(cg);
  void (^save)(void) = ^{
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
      [PHAssetChangeRequest creationRequestForAssetFromImage:image];
    } completionHandler:^(BOOL success, NSError *error) {
      dispatch_async(dispatch_get_main_queue(), ^{ result(success ? @"Photos" : nil); });
    }];
  };
  if (@available(iOS 14.0, *)) {
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly
                                               handler:^(PHAuthorizationStatus status) {
      if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) save();
      else dispatch_async(dispatch_get_main_queue(), ^{ result(nil); });
    }];
  } else {
    save();
  }
}

// ------------------------------------------------------------------ network

- (NSDictionary *)networkInfo {
  struct sockaddr_in zero;
  memset(&zero, 0, sizeof(zero));
  zero.sin_len = sizeof(zero);
  zero.sin_family = AF_INET;
  SCNetworkReachabilityRef r = SCNetworkReachabilityCreateWithAddress(NULL, (const struct sockaddr *)&zero);
  SCNetworkReachabilityFlags flags = 0;
  BOOL ok = r && SCNetworkReachabilityGetFlags(r, &flags);
  if (r) CFRelease(r);
  BOOL cellular = ok && (flags & kSCNetworkReachabilityFlagsIsWWAN);
  return @{@"metered" : @(cellular), @"cellular" : @(cellular), @"wifi" : @(ok && !cellular)};
}

@end
