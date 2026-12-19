//
//  POApplicationHelper.m
//  PullOverX
//
//  Created by Will Smillie on 4/8/19.
//

#import "POApplicationHelper.h"
#import <BaseBoard/BSPlatform.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface UIImage (POApplicationIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID
                                               format:(int)format
                                                scale:(CGFloat)scale;
@end

static NSString * const POEnabledPendingRespringKey = @"enabled-respring-pending";
static NSDictionary *POCachedSettings;
static NSSet<NSString *> *POExternalURLRoutingWhitelist;
static BOOL PORuntimeEnabled;
static BOOL PORuntimeEnabledInitialized;

static UIImage *POIconServicesImageForIdentifier(NSString *identifier) {
    if (identifier.length == 0 ||
        ![UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        return nil;
    }

    @try {
        return [UIImage _applicationIconImageForBundleIdentifier:identifier
                                                          format:0
                                                           scale:UIScreen.mainScreen.scale];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id POValueForKeySafely(id object, NSString *key) {
    if (!object || key.length == 0) {
        return nil;
    }
    @try {
        return [object valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

static BOOL POApplicationHasHiddenTag(id application) {
    SEL infoSelector = NSSelectorFromString(@"info");
    if (!application || ![application respondsToSelector:infoSelector]) {
        return NO;
    }

    id info = ((id (*)(id, SEL))objc_msgSend)(application, infoSelector);
    SEL hiddenSelector = NSSelectorFromString(@"hasHiddenTag");
    return [info respondsToSelector:hiddenSelector]
        ? ((BOOL (*)(id, SEL))objc_msgSend)(info, hiddenSelector)
        : NO;
}

static NSDictionary *POInfoDictionaryForBundleIdentifier(NSString *bundleId) {
    if (bundleId.length == 0) {
        return nil;
    }
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL proxySelector = NSSelectorFromString(@"bundleProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:proxySelector]) {
        return nil;
    }
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, proxySelector, bundleId);
    NSURL *bundleURL = POValueForKeySafely(proxy, @"bundleURL");
    if (![bundleURL isKindOfClass:[NSURL class]]) {
        return nil;
    }
    return [NSBundle bundleWithURL:bundleURL].infoDictionary;
}

static UIInterfaceOrientationMask POOrientationMaskFromStrings(NSArray *orientations) {
    UIInterfaceOrientationMask mask = 0;
    for (id value in orientations) {
        if (![value isKindOfClass:[NSString class]]) {
            continue;
        }
        if ([value isEqualToString:@"UIInterfaceOrientationPortrait"]) {
            mask |= UIInterfaceOrientationMaskPortrait;
        } else if ([value isEqualToString:@"UIInterfaceOrientationPortraitUpsideDown"]) {
            mask |= UIInterfaceOrientationMaskPortraitUpsideDown;
        } else if ([value isEqualToString:@"UIInterfaceOrientationLandscapeLeft"]) {
            mask |= UIInterfaceOrientationMaskLandscapeLeft;
        } else if ([value isEqualToString:@"UIInterfaceOrientationLandscapeRight"]) {
            mask |= UIInterfaceOrientationMaskLandscapeRight;
        }
    }
    return mask;
}

// 最近任务的字段随系统变化，避免用 KVC 异常枚举不存在的字段。
static id PORecentValue(id object, NSString *key) {
    if (![object respondsToSelector:NSSelectorFromString(key)] &&
        !class_getInstanceVariable(object_getClass(object), key.UTF8String) &&
        !class_getInstanceVariable(object_getClass(object), [@"_" stringByAppendingString:key].UTF8String)) {
        return nil;
    }
    return POValueForKeySafely(object, key);
}

static BOOL POVisitRecentApps(id object, NSUInteger depth, BOOL (^visit)(NSString *)) {
    if (!object || depth > 4) return NO;
    if ([object isKindOfClass:NSString.class]) return [object containsString:@"."] && visit(object);
    if ([object isKindOfClass:NSDictionary.class]) object = [object allValues];
    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class] ||
        [object isKindOfClass:NSOrderedSet.class]) {
        for (id value in object) {
            if (POVisitRecentApps(value, depth + 1, visit)) return YES;
        }
        return NO;
    }
    for (NSString *key in @[@"bundleIdentifier", @"displayIdentifier", @"applicationBundleIdentifier",
                            @"applicationIdentifier", @"identifier", @"allItems", @"items",
                            @"displayItems", @"application", @"app"]) {
        id value = PORecentValue(object, key);
        if (value && value != object && POVisitRecentApps(value, depth + 1, visit)) return YES;
    }
    return NO;
}

static id POSharedObjectForClass(Class cls) {
    for (NSString *selectorName in @[@"sharedInstance", @"sharedController", @"sharedModel", @"defaultInstance", @"defaultManager"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([cls respondsToSelector:selector]) {
            return ((id (*)(id, SEL))objc_msgSend)(cls, selector);
        }
    }
    return nil;
}

@implementation POApplicationHelper

+ (void)updateExternalURLRoutingCacheWithSettings:(NSDictionary *)settings {
    id rawWhitelist = settings[@"externalURLRoutingWhitelist"];
    NSMutableSet<NSString *> *whitelist = [NSMutableSet set];
    if ([rawWhitelist isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)rawWhitelist) {
            if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
                [whitelist addObject:value];
            }
        }
    }
    POExternalURLRoutingWhitelist = [whitelist copy];
}

+ (NSArray<NSString *> *)recentAppsWithCount:(int)count {
    if (count <= 0) return @[];
    NSString *front = [self frontMostBundleId];
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSet];
    BOOL (^visit)(NSString *) = ^BOOL(NSString *bundleId) {
        if (![front isEqualToString:bundleId] && ![apps containsObject:bundleId] &&
            [self isUserFacingApplicationBundleId:bundleId]) {
            [apps addObject:bundleId];
        }
        return apps.count >= (NSUInteger)count;
    };
    NSArray *keys = @[@"recentAppLayouts", @"appLayouts", @"recentLayouts", @"layouts", @"displayItems", @"items"];
    NSArray *classes = @[@"SBMainSwitcherViewController", @"SBMainSwitcherControllerCoordinator",
                         @"SBRecentDisplayManager", @"SBFluidSwitcherViewController",
                         @"SBAppSwitcherModel", @"SBRecentAppsController"];
    for (NSString *name in classes) {
        id source = POSharedObjectForClass(NSClassFromString(name));
        if (!source) continue;
        NSUInteger before = apps.count;
        for (NSString *key in keys) {
            if (POVisitRecentApps(PORecentValue(source, key), 0, visit)) return apps.array;
        }
        if (apps.count == before && POVisitRecentApps(source, 0, visit)) break;
    }
    return apps.array;
}

+ (NSArray<NSString *> *)quickSwitchBundleIdentifiers {
    NSDictionary *settings = [self settings];
    if ([settings[@"style"] isEqual:@"Recent Apps"]) {
        NSInteger count = [settings[@"recentAppsCount"] integerValue];
        return [self recentAppsWithCount:(int)MIN(99, MAX(0, count))];
    }
    NSArray *favorites = settings[@"favorites"];
    if (![favorites isKindOfClass:NSArray.class]) return @[];
    NSString *front = [self frontMostBundleId];
    NSMutableOrderedSet *apps = [NSMutableOrderedSet orderedSet];
    for (id value in favorites) {
        if ([value isKindOfClass:NSString.class] && ![front isEqualToString:value] &&
            [self isUserFacingApplicationBundleId:value]) [apps addObject:value];
    }
    return apps.array;
}

+(UIImage *)imageForBundleId:(NSString *)bundleId{
    return [self iconImageForIdentifier:bundleId];
}


+ (BOOL)isHomeScreenActive {
    Class workspaceClass = NSClassFromString(@"SBMainWorkspace");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if (![workspaceClass respondsToSelector:shared]) return NO;
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, shared);
    SEL active = NSSelectorFromString(@"isSpringBoardActive");
    return [workspace respondsToSelector:active] && ((BOOL (*)(id, SEL))objc_msgSend)(workspace, active);
}

+(NSString *)frontMostBundleId{
    id app = ((SpringBoard *)[UIApplication sharedApplication])._accessibilityFrontMostApplication;
    if ([app respondsToSelector:@selector(bundleIdentifier)]) {
        return [app bundleIdentifier];
    }
    if ([app respondsToSelector:@selector(displayIdentifier)]) {
        return [app displayIdentifier];
    }
    return nil;
}

+ (BOOL)isUserFacingApplicationBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) {
        return NO;
    }

    SBApplicationController *controller = [NSClassFromString(@"SBApplicationController") sharedInstance];
    SBApplication *application = [controller applicationWithBundleIdentifier:bundleId];
    if (!application) {
        return NO;
    }

    return !POApplicationHasHiddenTag(application);
}

+ (UIInterfaceOrientationMask)supportedInterfaceOrientationsForBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) {
        return UIInterfaceOrientationMaskPortrait;
    }
    NSDictionary *info = POInfoDictionaryForBundleIdentifier(bundleId);
    if (!info) {
        return UIInterfaceOrientationMaskPortrait;
    }
    NSString *idiomKey = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad
        ? @"UISupportedInterfaceOrientations~ipad"
        : @"UISupportedInterfaceOrientations~iphone";
    NSArray *orientations = [info[idiomKey] isKindOfClass:[NSArray class]] ? info[idiomKey] : nil;
    if (orientations.count == 0) {
        orientations = [info[@"UISupportedInterfaceOrientations"] isKindOfClass:[NSArray class]]
            ? info[@"UISupportedInterfaceOrientations"]
            : nil;
    }
    UIInterfaceOrientationMask mask = POOrientationMaskFromStrings(orientations);
    if (mask == 0) {
        mask = UIInterfaceOrientationMaskPortrait;
    }
    return mask;
}

+ (BOOL)supportsLandscapeWindowRatio {
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) return YES;
    BSPlatform *platform = [NSClassFromString(@"BSPlatform") sharedInstance];
    return platform.homeButtonType == BSHomeButtonTypeBorderless;
}

+(NSUserDefaults *)settingsDefaults{
    static NSUserDefaults *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.mlgm.pulloverx"];
        [defaults registerDefaults:@{
            @"enabled": @YES,
            @"favorites": @[],
            @"recentAppsCount": @12,
            @"quickSwitchAppSlots": @12,
            @"style": @"Recent Apps",
            @"leftHanded": @NO,
            @"hideOnScreenshot": @YES,
            @"hideLabels": @NO,
            @"handleSize": @34,
            @"nubHiddenPercentage": @67,
            @"landscapeBehavior": @"rotate",
            @"landscapeWindowRatio": @"native",
            @"externalURLRoutingEnabled": @NO,
            @"externalURLRoutingWhitelist": @[],
            @"hapticFeedback": @YES,
            @"soundFeedback": @YES,
            @"keyboardAvoiding": @YES,
            @"landscapeKeyboardZoom": @YES,
            @"autoNub": @NO,
            @"autoNub-time": @0,
            @"handleActivationGuard": @NO,
            POEnabledPendingRespringKey: @NO,
        }];
    });
    return defaults;
}
+(NSDictionary<NSString *, id> *)settings{
    @synchronized (self) {
        if (!POCachedSettings) {
            NSDictionary *snapshot = [[self settingsDefaults] dictionaryRepresentation];
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
            PORuntimeEnabledInitialized = YES;
            POCachedSettings = [snapshot copy];
            [self updateExternalURLRoutingCacheWithSettings:POCachedSettings];
        }
        return POCachedSettings;
    }
}
+ (void)reloadSettings {
    @synchronized (self) {
        NSDictionary *snapshot = [[self settingsDefaults] dictionaryRepresentation];
        BOOL pendingRespring = [snapshot[POEnabledPendingRespringKey] boolValue];
        if (!PORuntimeEnabledInitialized) {
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
            PORuntimeEnabledInitialized = YES;
        } else if (!pendingRespring) {
            PORuntimeEnabled = [snapshot[@"enabled"] boolValue];
        }

        NSMutableDictionary *effectiveSettings = [snapshot mutableCopy];
        effectiveSettings[@"enabled"] = @(PORuntimeEnabled);
        POCachedSettings = [effectiveSettings copy];
        [self updateExternalURLRoutingCacheWithSettings:POCachedSettings];
    }
}
+ (BOOL)isEnabled {
    return [[self settings][@"enabled"] boolValue];
}

+ (BOOL)isExternalURLRoutingEnabled {
    return [[self settings][@"externalURLRoutingEnabled"] boolValue];
}

+ (BOOL)isExternalURLRoutingTargetBundleId:(NSString *)bundleId {
    if (bundleId.length == 0 || ![self isExternalURLRoutingEnabled]) {
        return NO;
    }
    @synchronized (self) {
        return [POExternalURLRoutingWhitelist containsObject:bundleId];
    }
}

+ (UIImage *)iconImageForIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }

    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
        UIImage *iconServicesImage = POIconServicesImageForIdentifier(identifier);
        if (iconServicesImage) {
            return iconServicesImage;
        }
    }

    Class iconControllerClass = NSClassFromString(@"SBIconController");
    if (!iconControllerClass || ![iconControllerClass respondsToSelector:@selector(sharedInstance)]) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIconController *iconController = [iconControllerClass sharedInstance];
    if (!iconController) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIconModel *iconModel = nil;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26) {
        if (![iconController respondsToSelector:@selector(iconModel)]) {
            return POIconServicesImageForIdentifier(identifier);
        }
        iconModel = iconController.iconModel;
    } else {
        if (![iconController respondsToSelector:@selector(model)]) {
            return POIconServicesImageForIdentifier(identifier);
        }
        iconModel = iconController.model;
    }
    if (!iconModel || ![iconModel respondsToSelector:@selector(applicationIconForBundleIdentifier:)]) {
        return POIconServicesImageForIdentifier(identifier);
    }

    SBIcon *icon = [iconModel applicationIconForBundleIdentifier:identifier];
    SBHIconImageCache *cache = iconController.tableUIIconImageCache;
    if (!icon || !cache || ![cache respondsToSelector:@selector(imageForIcon:)]) {
        return POIconServicesImageForIdentifier(identifier);
    }
    UIImage *cachedImage = [cache imageForIcon:icon];
    return cachedImage ?: POIconServicesImageForIdentifier(identifier);
}


@end
