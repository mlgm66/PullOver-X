#import "POExternalActivationCoordinator.h"

#import <dlfcn.h>
#import <objc/message.h>

#import "ContextHostManager.h"
#import "POApplicationHelper.h"
#import "POXWindow.h"

typedef void (^POExternalOpenCompletion)(NSError *error);

static const NSTimeInterval POExternalRouteTimeout = 3;

static id POExternalReadObject(id object, SEL selector) {
    if (!object || !selector || ![object respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *POExternalBundleIdentifier(id object) {
    id value = POExternalReadObject(object, NSSelectorFromString(@"bundleIdentifier"));
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSString *POExternalBundleIdentifierOrString(id object) {
    if ([object isKindOfClass:[NSString class]]) {
        return object;
    }
    return POExternalBundleIdentifier(object);
}

static NSString *POExternalStringConstant(const char *symbolName) {
    if (!symbolName) {
        return nil;
    }
    void *address = dlsym(RTLD_DEFAULT, symbolName);
    if (!address) {
        return nil;
    }
    NSString * __unsafe_unretained *symbol = (NSString * __unsafe_unretained *)address;
    return [*symbol isKindOfClass:[NSString class]] ? *symbol : nil;
}

static NSString *POExternalActivateSuspendedOptionKey(void) {
    static NSString *key;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        key = POExternalStringConstant("FBSOpenApplicationOptionKeyActivateSuspended");
    });
    return key;
}

static NSString *POExternalPayloadOptionsKey(void) {
    static NSString *key;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        key = POExternalStringConstant("FBSOpenApplicationOptionKeyPayloadOptions");
    });
    return key;
}

static NSDictionary *POExternalOptionsDictionary(id options) {
    if ([options isKindOfClass:[NSDictionary class]]) {
        return options;
    }
    id dictionary = POExternalReadObject(options, NSSelectorFromString(@"dictionary"));
    return [dictionary isKindOfClass:[NSDictionary class]] ? dictionary : nil;
}

static NSURL *POExternalURLFromOptions(id options) {
    id value = POExternalReadObject(options, NSSelectorFromString(@"url"));
    if ([value isKindOfClass:[NSURL class]]) {
        return value;
    }
    NSDictionary *dictionary = POExternalOptionsDictionary(options);
    value = dictionary[@"__PayloadURL"];
    if ([value isKindOfClass:[NSURL class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSString class]]) {
        return [NSURL URLWithString:value];
    }
    return nil;
}

static id POExternalBannerDestination(void) {
    id dispatcher = POExternalReadObject(UIApplication.sharedApplication, NSSelectorFromString(@"notificationDispatcher"));
    return POExternalReadObject(dispatcher, NSSelectorFromString(@"bannerDestination"));
}

static id POExternalPresentedNotificationRequest(id destination) {
    id banner = POExternalReadObject(destination, NSSelectorFromString(@"presentedBanner"));
    return POExternalReadObject(banner, NSSelectorFromString(@"notificationRequest"));
}

static id POExternalNotificationIdentifier(id notification) {
    return POExternalReadObject(POExternalReadObject(notification, @selector(request)), @selector(identifier));
}

static id POExternalTappedBannerRequest(id options, id origin, NSString *target) {
    NSDictionary *dictionary = POExternalOptionsDictionary(options);
    SEL pid = NSSelectorFromString(@"pid");
    if (![dictionary[@"__LaunchOrigin"] isEqual:@"BulletinDestinationBanner"] ||
        ![origin respondsToSelector:pid] ||
        ((pid_t (*)(id, SEL))objc_msgSend)(origin, pid) != NSProcessInfo.processInfo.processIdentifier) {
        return nil;
    }
    NSArray *actions = dictionary[@"__Actions"];
    if (![actions isKindOfClass:NSArray.class] || actions.count != 1) {
        return nil;
    }
    id response = POExternalReadObject(actions.firstObject, @selector(response));
    static NSString *defaultAction;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaultAction = POExternalStringConstant("UNNotificationDefaultActionIdentifier");
    });
    if (![response isKindOfClass:NSClassFromString(@"UNNotificationResponse")] ||
        ![POExternalReadObject(response, @selector(actionIdentifier)) isEqual:defaultAction]) {
        return nil;
    }

    id destination = POExternalBannerDestination();
    if (![destination respondsToSelector:NSSelectorFromString(@"_dismissPresentedBannerAnimated:reason:forceIfSticky:")]) {
        return nil;
    }
    id request = POExternalPresentedNotificationRequest(destination);
    id identifier = POExternalNotificationIdentifier(POExternalReadObject(response, @selector(notification)));
    id displayed = POExternalNotificationIdentifier(POExternalReadObject(request, NSSelectorFromString(@"userNotification")));
    return [POExternalReadObject(request, @selector(sectionIdentifier)) isEqual:target] &&
        [identifier isKindOfClass:NSString.class] && [identifier isEqual:displayed] ? request : nil;
}

static void POExternalDismissTappedBanner(id request) {
    id destination = POExternalBannerDestination();
    SEL dismiss = NSSelectorFromString(@"_dismissPresentedBannerAnimated:reason:forceIfSticky:");
    if (request == POExternalPresentedNotificationRequest(destination) && [destination respondsToSelector:dismiss]) {
        ((void (*)(id, SEL, BOOL, id, BOOL))objc_msgSend)(destination, dismiss, YES,
            @"SBBannerRevocationReasonBannerDestinationBackgroundDefaultAction", YES);
    }
}

static NSString *POExternalPayloadSourceBundleIdentifierFromOptions(id options) {
    NSDictionary *dictionary = POExternalOptionsDictionary(options);
    NSString *payloadOptionsKey = POExternalPayloadOptionsKey();
    if (payloadOptionsKey.length == 0) {
        return nil;
    }
    id payloadOptions = dictionary[payloadOptionsKey];
    if (![payloadOptions isKindOfClass:[NSDictionary class]]) {
        return nil;
    }

    id sourceBundleId = payloadOptions[UIApplicationLaunchOptionsSourceApplicationKey];
    return [sourceBundleId isKindOfClass:[NSString class]] ? sourceBundleId : nil;
}

static NSString *POExternalOriginBundleIdentifier(id origin) {
    NSString *bundleId = POExternalBundleIdentifierOrString(origin);
    if (bundleId.length > 0) {
        return bundleId;
    }
    for (NSString *selectorName in @[ @"clientProcess", @"process", @"originatingProcess", @"sourceProcess" ]) {
        id nested = POExternalReadObject(origin, NSSelectorFromString(selectorName));
        bundleId = POExternalBundleIdentifier(nested);
        if (bundleId.length > 0) {
            return bundleId;
        }
    }
    return nil;
}

static NSString *POExternalTargetBundleIdentifierFromRequest(id request) {
    for (NSString *selectorName in @[
        @"bundleIdentifier",
        @"targetBundleIdentifier",
        @"applicationBundleIdentifier",
        @"applicationIdentifier"
    ]) {
        NSString *bundleId = POExternalBundleIdentifierOrString(
            POExternalReadObject(request, NSSelectorFromString(selectorName)));
        if (bundleId.length > 0) {
            return bundleId;
        }
    }

    for (NSString *selectorName in @[@"application", @"targetApplication"]) {
        NSString *bundleId = POExternalBundleIdentifierOrString(
            POExternalReadObject(request, NSSelectorFromString(selectorName)));
        if (bundleId.length > 0) {
            return bundleId;
        }
    }
    return nil;
}

static BOOL POExternalIsUserApplicationBundleIdentifier(NSString *bundleId) {
    return bundleId.length > 0 &&
        [POApplicationHelper isUserFacingApplicationBundleId:bundleId];
}

static NSString *POExternalUserSource(NSString *direct, NSString *payload, BOOL openingFile) {
    if (POExternalIsUserApplicationBundleIdentifier(direct)) {
        if (openingFile && ![direct isEqualToString:payload] &&
            POExternalIsUserApplicationBundleIdentifier(payload)) {
            return nil;
        }
        return direct;
    }
    return POExternalIsUserApplicationBundleIdentifier(payload) ? payload : nil;
}

static NSString *POExternalForegroundSource(BOOL notificationBanner) {
    NSString *front = [POApplicationHelper frontMostBundleId];
    if (front.length && ![front isEqualToString:@"com.apple.springboard"]) {
        return POExternalIsUserApplicationBundleIdentifier(front) ? front : nil;
    }
    if (!notificationBanner || ![POApplicationHelper isHomeScreenActive]) {
        return nil;
    }
    return @"com.apple.springboard";
}

static BOOL POExternalDeviceUnlocked(void) {
    id lock = POExternalReadObject(NSClassFromString(@"SBLockScreenManager"), NSSelectorFromString(@"sharedInstance"));
    SEL locked = NSSelectorFromString(@"isUILocked");
    return [lock respondsToSelector:locked] && !((BOOL (*)(id, SEL))objc_msgSend)(lock, locked);
}

static PullOverViewController *POExternalVisibleController(void) {
    POXWindow *window = (POXWindow *)[POXWindow sharedWindow];
    UIView *view = window.controller.viewIfLoaded;
    if (![POApplicationHelper isEnabled] || !view || view.window != window ||
        window.hidden || window.alpha <= 0.01 || !window.userInteractionEnabled ||
        view.hidden || view.alpha <= 0.01 || !view.userInteractionEnabled) {
        return nil;
    }
    return window.controller;
}

static id POExternalSuspendedOptions(id options, BOOL canReplaceDictionary) {
    NSDictionary *dictionary = POExternalOptionsDictionary(options);
    NSString *key = POExternalActivateSuspendedOptionKey();
    id suspended = key ? dictionary[key] : nil;
    if (!dictionary || !key || (suspended && (![suspended respondsToSelector:@selector(boolValue)] || [suspended boolValue]))) {
        return nil;
    }
    NSMutableDictionary *prepared = [dictionary mutableCopy];
    prepared[key] = @YES;
    if (canReplaceDictionary && [options isKindOfClass:NSDictionary.class]) {
        return [prepared copy];
    }
    SEL setter = NSSelectorFromString(@"setDictionary:");
    if (![options respondsToSelector:setter]) {
        return nil;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(options, setter, prepared);
    return options;
}

static NSString *POExternalTargetBundleIdentifier(id transitionRequest,
                                                  NSString *hostedBundleId,
                                                  NSString *sourceBundleId) {
    id entities = POExternalReadObject(transitionRequest,
                                       NSSelectorFromString(@"toApplicationSceneEntities"));
    if (![entities respondsToSelector:@selector(objectEnumerator)]) {
        return nil;
    }

    NSString *fallbackTarget = nil;
    NSEnumerator *enumerator = [entities objectEnumerator];
    for (id entity in enumerator) {
        id application = POExternalReadObject(entity, NSSelectorFromString(@"application"));
        NSString *bundleId = POExternalBundleIdentifier(application);
        if (bundleId.length == 0) {
            continue;
        }
        if (![bundleId isEqualToString:sourceBundleId] &&
            [bundleId isEqualToString:hostedBundleId]) {
            return bundleId;
        }
        if (![bundleId isEqualToString:sourceBundleId] && fallbackTarget.length == 0) {
            fallbackTarget = bundleId;
        }
    }
    return fallbackTarget;
}

static BOOL POExternalTransitionContainsBundleIdentifier(id transitionRequest,
                                                          NSString *bundleId) {
    if (bundleId.length == 0) {
        return NO;
    }
    id entities = POExternalReadObject(transitionRequest,
                                       NSSelectorFromString(@"toApplicationSceneEntities"));
    if (![entities respondsToSelector:@selector(objectEnumerator)]) {
        return NO;
    }
    for (id entity in [entities objectEnumerator]) {
        id application = POExternalReadObject(entity, NSSelectorFromString(@"application"));
        if ([POExternalBundleIdentifier(application) isEqualToString:bundleId]) {
            return YES;
        }
    }
    return NO;
}

@interface POExternalActivationCoordinator ()
@property (nonatomic, assign) NSUInteger routeRequestGeneration;
@property (nonatomic, assign) NSUInteger nativeRouteGeneration;
@property (nonatomic, copy) NSString *pendingNativeTargetBundleId;
@end

@implementation POExternalActivationCoordinator

+ (instancetype)sharedInstance {
    static POExternalActivationCoordinator *sharedInstance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [POExternalActivationCoordinator new];
    });
    return sharedInstance;
}

- (NSString *)eligibleSourceForTarget:(NSString *)target
                              options:(id)options
                                  url:(NSURL *)url
                         directSource:(NSString *)directSource
                  notificationBanner:(BOOL)notificationBanner
                           controller:(PullOverViewController *)controller {
    if (!controller || !POExternalIsUserApplicationBundleIdentifier(target)) {
        return nil;
    }
    BOOL insidePanel = controller.isPanelActive;
    if (!insidePanel && (!controller.canOpenForExternalURL || self.pendingNativeTargetBundleId ||
        ![POApplicationHelper isExternalURLRoutingTargetBundleId:target])) {
        return nil;
    }

    NSString *source = nil;
    BOOL useForeground = notificationBanner;
    if (!notificationBanner) {
        NSString *payload = POExternalPayloadSourceBundleIdentifierFromOptions(options);
        id documentFlag = POExternalOptionsDictionary(options)[@"__DocumentOpen4LS"];
        if (documentFlag && ![documentFlag respondsToSelector:@selector(boolValue)]) return nil;
        BOOL documentOpen = [documentFlag boolValue];
        BOOL openingFile = url.isFileURL || documentOpen;
        if (openingFile && ([directSource isEqualToString:@"com.apple.sharingd"] ||
                            [payload isEqualToString:@"com.apple.sharingd"])) {
            if (!url.isFileURL || !documentOpen || ![directSource isEqualToString:payload]) return nil;
            useForeground = YES;
        } else {
            source = POExternalUserSource(directSource, payload, openingFile);
        }
    }

    if (insidePanel) {
        if (useForeground || controller.isPanelTransitioning || ![ContextHostManager sharedInstance].isForegroundLeaseActive ||
            ![[ContextHostManager activeHostedBundleId] isEqualToString:source]) {
            return nil;
        }
    } else {
        NSString *front = POExternalForegroundSource(notificationBanner);
        if (!useForeground && ![front isEqualToString:source]) return nil;
        source = front;
    }
    if (!source || [source isEqualToString:target]) return nil;
    return source;
}

- (NSUInteger)beginNativeRouteToTarget:(NSString *)target {
    NSUInteger generation = ++self.nativeRouteGeneration;
    self.pendingNativeTargetBundleId = target;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(POExternalRouteTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation == self.nativeRouteGeneration) {
            self.pendingNativeTargetBundleId = nil;
        }
    });
    return generation;
}

- (id)prepareOptions:(id)options
        targetBundleId:(NSString *)target
        directSourceId:(NSString *)directSource
          bannerRequest:(id)bannerRequest
  canReplaceDictionary:(BOOL)canReplaceDictionary
                result:(POExternalOpenCompletion)result
          routedResult:(id __autoreleasing *)routedResult {
    NSURL *url = bannerRequest ? nil : POExternalURLFromOptions(options);
    if (!bannerRequest && (!url.scheme.length ||
        [POExternalOptionsDictionary(options)[@"__LaunchOrigin"] isEqual:@"BulletinDestinationBanner"])) {
        return options;
    }
    PullOverViewController *controller = POExternalVisibleController();
    NSString *source = [self eligibleSourceForTarget:target options:options url:url
                                        directSource:directSource notificationBanner:(bannerRequest != nil)
                                          controller:controller];
    if (!source || !POExternalDeviceUnlocked()) {
        return options;
    }
    id prepared = POExternalSuspendedOptions(options, canReplaceDictionary);
    if (!prepared) {
        return options;
    }

    ContextHostManager *manager = [ContextHostManager sharedInstance];
    BOOL insidePanel = controller.isPanelActive;
    NSUInteger lease = manager.activeLeaseGeneration;
    NSUInteger generation = insidePanel ? ++self.routeRequestGeneration : [self beginNativeRouteToTarget:target];

    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + POExternalRouteTimeout;
    POExternalOpenCompletion completion = ^(NSError *error) {
        if (result) {
            result(error);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (insidePanel) {
                if (generation != self.routeRequestGeneration) return;
                self.routeRequestGeneration++;
            } else {
                if (generation != self.nativeRouteGeneration || !self.pendingNativeTargetBundleId) return;
                self.pendingNativeTargetBundleId = nil;
            }
            if (error || NSProcessInfo.processInfo.systemUptime >= deadline || !POExternalDeviceUnlocked()) return;
            PullOverViewController *current = POExternalVisibleController();
            if (insidePanel) {
                if (current.isPanelActive && !current.isPanelTransitioning && manager.isForegroundLeaseActive &&
                    manager.activeLeaseGeneration == lease &&
                    [[ContextHostManager activeHostedBundleId] isEqualToString:source]) {
                    [current routeExternalApplicationInsidePullOver:target];
                }
                return;
            }
            if (current.canOpenForExternalURL &&
                [POApplicationHelper isExternalURLRoutingTargetBundleId:target] &&
                [POExternalForegroundSource(bannerRequest != nil) isEqualToString:source]) {
                if ([current beginExternalHostedApplication:target deferOpen:NO] && bannerRequest) {
                    POExternalDismissTappedBanner(bannerRequest);
                }
            }
        });
    };
    *routedResult = [completion copy];
    return prepared;
}

- (id)prepareOpenApplicationRequestIfNeeded:(id)request completion:(id)completion {
    SEL trusted = NSSelectorFromString(@"isTrusted");
    if (!NSThread.isMainThread || ![request respondsToSelector:trusted] ||
        !((BOOL (*)(id, SEL))objc_msgSend)(request, trusted)) {
        return completion;
    }
    id routed = completion;
    id client = POExternalReadObject(request, NSSelectorFromString(@"clientProcess"));
    [self prepareOptions:POExternalReadObject(request, NSSelectorFromString(@"options"))
          targetBundleId:POExternalTargetBundleIdentifierFromRequest(request)
          directSourceId:POExternalBundleIdentifierOrString(client)
           bannerRequest:nil
    canReplaceDictionary:NO
                  result:completion
            routedResult:&routed];
    return routed;
}

- (id)prepareTrustedWorkspaceOpenApplication:(id)application
                                     options:(id)options
                                      origin:(id)origin
                                      result:(id)result
                                routedResult:(id __autoreleasing *)routedResult {
    if (!routedResult) {
        return options;
    }
    *routedResult = result;
    if (!NSThread.isMainThread) {
        return options;
    }
    NSString *target = POExternalBundleIdentifierOrString(application);
    return [self prepareOptions:options
                 targetBundleId:target
                 directSourceId:POExternalOriginBundleIdentifier(origin)
                  bannerRequest:POExternalTappedBannerRequest(options, origin, target)
           canReplaceDictionary:YES
                         result:result
                   routedResult:routedResult];
}

- (void)prepareNativeTakeoverForTransitionRequestIfNeeded:(id)transitionRequest {
    if (!NSThread.isMainThread || !transitionRequest || ![POApplicationHelper isEnabled]) {
        return;
    }

    NSString *pendingTargetBundleId = self.pendingNativeTargetBundleId;
    if (POExternalTransitionContainsBundleIdentifier(transitionRequest, pendingTargetBundleId)) {
        return;
    }

    ContextHostManager *manager = [ContextHostManager sharedInstance];
    NSString *hostedBundleId = [ContextHostManager activeHostedBundleId];
    if (!manager.isForegroundLeaseActive || hostedBundleId.length == 0) {
        return;
    }

    id originatingProcess = POExternalReadObject(transitionRequest,
                                                 NSSelectorFromString(@"originatingProcess"));
    NSString *sourceBundleId = POExternalBundleIdentifierOrString(originatingProcess);
    NSString *targetBundleId = POExternalTargetBundleIdentifier(transitionRequest,
                                                                hostedBundleId,
                                                                sourceBundleId);
    if (targetBundleId.length == 0 || [targetBundleId isEqualToString:sourceBundleId]) {
        return;
    }

    BOOL hostedIsTarget = [hostedBundleId isEqualToString:targetBundleId];
    BOOL hostedIsSource = [hostedBundleId isEqualToString:sourceBundleId];
    if (!hostedIsTarget || hostedIsSource) {
        return;
    }

    POXWindow *pullOverWindow = (POXWindow *)[POXWindow sharedWindow];
    [pullOverWindow.controller prepareForNativeApplicationTakeover:targetBundleId];
}

@end
