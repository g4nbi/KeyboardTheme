// Keyboard Theme - color presets / custom hex, background image, rain & snow.
// Settings are read from the "com.ganbi.kbtheme" preference domain and are
// edited in Tweak Settings (PreferenceLoader bundle in /prefs).

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define KB_DOMAIN @"com.ganbi.kbtheme"

@interface UIKeyboardLayoutStar : UIView
@end

@interface UIPredictionViewController : UIViewController
@end

#pragma mark - Prefs snapshot

static NSDictionary *gPrefs;
static UIColor *gColor;
static UIImage *gImage;
static NSData *gImageData;
static int gEffect;              // 0 none, 1 rain, 2 snow
static BOOL gActive;             // any theming enabled
static BOOL gOverrideStyle;      // force light/dark key text
static BOOL gOverrideOpacity;    // make keys translucent
static BOOL gLightKeys;
static double gKeyOpacity = 0.6;
static NSHashTable *gHosts;
static char kKBViewKey;

static BOOL KBBool(NSString *key, BOOL def) {
    id v = gPrefs[key];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}

static double KBNum(NSString *key, double def) {
    id v = gPrefs[key];
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
}

static NSString *KBStr(NSString *key, NSString *def) {
    id v = gPrefs[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : def;
}

static UIColor *KBColorFromHex(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]]) return nil;
    NSString *s = [[hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length == 3) {
        unichar c0 = [s characterAtIndex:0], c1 = [s characterAtIndex:1], c2 = [s characterAtIndex:2];
        s = [NSString stringWithFormat:@"%C%C%C%C%C%C", c0, c0, c1, c1, c2, c2];
    }
    if (s.length != 6 && s.length != 8) return nil;
    NSScanner *scanner = [NSScanner scannerWithString:s];
    unsigned long long v = 0;
    if (![scanner scanHexLongLong:&v] || !scanner.isAtEnd) return nil;
    CGFloat r, g, b, a = 1.0;
    if (s.length == 8) {
        r = ((v >> 24) & 0xFF) / 255.0;
        g = ((v >> 16) & 0xFF) / 255.0;
        b = ((v >> 8) & 0xFF) / 255.0;
        a = (v & 0xFF) / 255.0;
    } else {
        r = ((v >> 16) & 0xFF) / 255.0;
        g = ((v >> 8) & 0xFF) / 255.0;
        b = (v & 0xFF) / 255.0;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static BOOL KBIsLight(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([c getRed:&r green:&g blue:&b alpha:&a]) {
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6;
    }
    CGFloat w = 0;
    [c getWhite:&w alpha:&a];
    return w > 0.6;
}

static UIColor *KBPresetColor(NSString *preset) {
    if ([preset isEqualToString:@"stock"]) return nil;
    if ([preset isEqualToString:@"custom"]) return KBColorFromHex(KBStr(@"customHex", @"#1E90FF"));
    NSDictionary *map = @{
        @"midnight": @"#0F1220",
        @"ocean":    @"#0B3C5D",
        @"rose":     @"#E8567A",
        @"forest":   @"#1B4332",
        @"lavender": @"#7B6CF6",
        @"sunset":   @"#F0803C",
        @"snow":     @"#F5F7FA",
    };
    return KBColorFromHex(map[preset] ?: map[@"midnight"]);
}

static void KBReloadPrefs(void) {
    NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:KB_DOMAIN];
    gPrefs = [ud dictionaryRepresentation] ?: @{};

    BOOL enabled = KBBool(@"enabled", YES);
    gColor = enabled ? KBPresetColor(KBStr(@"preset", @"midnight")) : nil;

    id data = gPrefs[@"bgImageData"];
    BOOL wantImage = enabled && KBBool(@"bgImageEnabled", NO) &&
                     [data isKindOfClass:[NSData class]] && [(NSData *)data length] > 0;
    if (wantImage) {
        if (!gImage || ![(NSData *)data isEqualToData:gImageData]) {
            gImage = [UIImage imageWithData:(NSData *)data];
            gImageData = (NSData *)data;
        }
    } else {
        gImage = nil;
        gImageData = nil;
    }

    NSString *eff = KBStr(@"effect", @"none");
    gEffect = !enabled ? 0 : ([eff isEqualToString:@"rain"] ? 1 : ([eff isEqualToString:@"snow"] ? 2 : 0));

    NSString *style = KBStr(@"keyStyle", @"auto");
    gActive = enabled && (gColor != nil || gImage != nil || gEffect != 0);
    gOverrideStyle = gActive && (gColor != nil || gImage != nil || ![style isEqualToString:@"auto"]);
    gOverrideOpacity = gActive && (gColor != nil || gImage != nil);

    double op = KBNum(@"keyOpacity", 0.6);
    gKeyOpacity = MAX(0.1, MIN(1.0, op));

    if ([style isEqualToString:@"light"]) gLightKeys = YES;
    else if ([style isEqualToString:@"dark"]) gLightKeys = NO;
    else gLightKeys = (gImage == nil && gColor != nil && KBIsLight(gColor));
}

#pragma mark - Theme view (color + image + blur + particles)

static UIImage *KBParticle(BOOL rain) {
    static UIImage *rainImg, *snowImg;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGSize rs = CGSizeMake(2, 18), ss = CGSizeMake(10, 10);
        rainImg = [[[UIGraphicsImageRenderer alloc] initWithSize:rs] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor whiteColor] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, rs.width, rs.height) cornerRadius:1] fill];
        }];
        snowImg = [[[UIGraphicsImageRenderer alloc] initWithSize:ss] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor whiteColor] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, ss.width, ss.height)] fill];
        }];
    });
    return rain ? rainImg : snowImg;
}

@interface KBThemeView : UIView
- (void)apply;
@end

@implementation KBThemeView {
    UIImageView *_image;
    UIVisualEffectView *_blur;
    CAEmitterLayer *_emitter;
    CGSize _lastSize;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        UIViewAutoresizing flex = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        _image = [[UIImageView alloc] initWithFrame:self.bounds];
        _image.contentMode = UIViewContentModeScaleAspectFill;
        _image.clipsToBounds = YES;
        _image.autoresizingMask = flex;
        [self addSubview:_image];

        _blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
        _blur.frame = self.bounds;
        _blur.autoresizingMask = flex;
        _blur.hidden = YES;
        [self addSubview:_blur];

        _emitter = [CAEmitterLayer layer];
        _emitter.hidden = YES;
        [self.layer addSublayer:_emitter];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(_lastSize, self.bounds.size)) {
        _lastSize = self.bounds.size;
        [self rebuildEmitter];
    }
}

- (void)apply {
    self.backgroundColor = gColor ?: [UIColor clearColor];
    _image.image = gImage;
    _image.hidden = (gImage == nil);
    _image.alpha = MAX(0.0, MIN(1.0, KBNum(@"bgImageOpacity", 1.0)));
    double blur = MAX(0.0, MIN(1.0, KBNum(@"bgBlur", 0.0)));
    _blur.hidden = (gImage == nil || blur < 0.02);
    _blur.alpha = blur;
    [self rebuildEmitter];
}

- (void)rebuildEmitter {
    if (gEffect == 0 || CGRectIsEmpty(self.bounds)) {
        _emitter.emitterCells = nil;
        _emitter.hidden = YES;
        return;
    }
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    double amount = MAX(0.05, KBNum(@"effectAmount", 0.5));
    double speed  = MAX(0.1, KBNum(@"effectSpeed", 1.0));
    double size   = MAX(0.2, KBNum(@"effectSize", 1.0));

    _emitter.hidden = NO;
    _emitter.frame = self.bounds;
    _emitter.emitterShape = kCAEmitterLayerLine;
    _emitter.emitterPosition = CGPointMake(w / 2.0, -8);
    _emitter.emitterSize = CGSizeMake(w, 1);

    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.emissionLongitude = M_PI_2; // straight down
    if (gEffect == 1) {              // rain
        double v = 520.0 * speed;
        cell.contents = (id)KBParticle(YES).CGImage;
        cell.birthRate = 90.0 * amount;
        cell.velocity = v;
        cell.velocityRange = v * 0.2;
        cell.lifetime = (h + 40.0) / (v * 0.8);
        cell.emissionRange = 0.05;
        cell.scale = 0.8 * size;
        cell.scaleRange = 0.2 * size;
        cell.color = [UIColor colorWithRed:0.75 green:0.88 blue:1.0 alpha:0.55].CGColor;
        cell.alphaRange = 0.2;
    } else {                         // snow
        double v = 55.0 * speed;
        cell.contents = (id)KBParticle(NO).CGImage;
        cell.birthRate = 28.0 * amount;
        cell.velocity = v;
        cell.velocityRange = v * 0.5;
        cell.lifetime = (h + 40.0) / (v * 0.5);
        cell.emissionRange = M_PI / 6.0;
        cell.scale = 0.5 * size;
        cell.scaleRange = 0.35 * size;
        cell.color = [UIColor colorWithWhite:1.0 alpha:0.9].CGColor;
        cell.alphaRange = 0.3;
    }
    _emitter.emitterCells = @[cell];
}

@end

#pragma mark - Attaching the theme view to the keyboard

static void KBAttach(UIView *host) {
    [gHosts addObject:host];
    KBThemeView *v = objc_getAssociatedObject(host, &kKBViewKey);

    if (!gActive) {
        if (v) {
            [v removeFromSuperview];
            objc_setAssociatedObject(host, &kKBViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (!v) {
        v = [[KBThemeView alloc] initWithFrame:host.bounds];
        objc_setAssociatedObject(host, &kKBViewKey, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [v apply];
    }
    if (v.superview != host) {
        [host insertSubview:v atIndex:0];
    } else if (host.subviews.firstObject != v) {
        [host sendSubviewToBack:v];
    }
    if (!CGRectEqualToRect(v.frame, host.bounds)) v.frame = host.bounds;
}

static void KBPurgeKeyboardCache(void) {
    @try {
        Class cacheClass = NSClassFromString(@"UIKeyboardCache");
        SEL shared = NSSelectorFromString(@"sharedInstance");
        if (!cacheClass || ![cacheClass respondsToSelector:shared]) return;
        id cache = ((id (*)(id, SEL))objc_msgSend)(cacheClass, shared);
        id store = [cache valueForKey:@"_store"];
        SEL purge = NSSelectorFromString(@"purge");
        if (store && [store respondsToSelector:purge]) {
            ((void (*)(id, SEL))objc_msgSend)(store, purge);
        }
    } @catch (NSException *e) {
    }
}

static void KBPrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                           const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        KBReloadPrefs();
        KBPurgeKeyboardCache();
        for (UIView *host in gHosts.allObjects) {
            KBAttach(host);
            KBThemeView *v = objc_getAssociatedObject(host, &kKBViewKey);
            [v apply];
            [host setNeedsLayout];
        }
    });
}

#pragma mark - Hooks

%hook UIKeyboardLayoutStar
- (void)didMoveToWindow {
    %orig;
    KBAttach(self);
}
- (void)layoutSubviews {
    %orig;
    KBAttach(self);
}
%end

// Prediction (QuickType) bar follows the theme color.
%hook UIPredictionViewController
- (void)loadView {
    %orig;
    if (gActive && gColor) {
        ((UIViewController *)self).view.backgroundColor = gColor;
    }
}
%end

// Key text style (light / dark). Hooked only if the selector exists on this iOS build.
%group LightHook
%hook UIKBRenderConfig
- (BOOL)lightKeyboard {
    if (gOverrideStyle) return gLightKeys;
    return %orig;
}
%end
%end

// Key translucency so the theme shows through the keys.
%group OpacityHook
%hook UIKBRenderConfig
- (double)keycapOpacity {
    if (gOverrideOpacity) return gKeyOpacity;
    return %orig;
}
%end
%end

%ctor {
    @autoreleasepool {
        gHosts = [NSHashTable weakObjectsHashTable];
        KBReloadPrefs();

        Class cfg = NSClassFromString(@"UIKBRenderConfig");
        if (cfg && class_getInstanceMethod(cfg, NSSelectorFromString(@"lightKeyboard"))) {
            %init(LightHook);
        }
        if (cfg && class_getInstanceMethod(cfg, NSSelectorFromString(@"keycapOpacity"))) {
            %init(OpacityHook);
        }
        %init(_ungrouped);

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                        KBPrefsChanged, CFSTR("com.ganbi.kbtheme/prefschanged"),
                                        NULL, CFNotificationSuspensionBehaviorCoalesce);
    }
}
