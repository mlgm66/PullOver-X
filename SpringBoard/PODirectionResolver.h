#import "POWindowGeometry.h"

typedef NS_ENUM(NSInteger, POLandscapeBehavior) {
    POLandscapeBehaviorRotate,
    POLandscapeBehaviorLock,
    POLandscapeBehaviorHide,
};

typedef NS_ENUM(NSInteger, POLandscapeVisibility) {
    POLandscapeVisibilityUnresolved,
    POLandscapeVisibilityVisible,
    POLandscapeVisibilityBehaviorHidden,
    POLandscapeVisibilityDisabled,
};

typedef NS_ENUM(NSInteger, PODeviceForm) {
    PODeviceFormPhoneFixedSpringBoard,
    PODeviceFormPadRotatingSpringBoard,
};

typedef struct {
    POLandscapeVisibility visibility;
    UIInterfaceOrientation sourceOrientation;
    UIInterfaceOrientation targetOrientation;
} POLandscapeDecision;

typedef struct {
    UIInterfaceOrientation springBoardOrientation;
    UIInterfaceOrientation sourceSceneOrientation;
    UIInterfaceOrientation sceneOrientation;
    UIInterfaceOrientation committedOrientation;
    UIInterfaceOrientation windowAppliedOrientation;
    BOOL sceneIsCurrent;
    BOOL committedIsCurrent;
    BOOL enabled;
    POLandscapeBehavior behavior;
    PODeviceForm deviceForm;
    NSTimeInterval requestedDuration;
    NSTimeInterval fallbackDuration;
} PODirectionResolverInput;

typedef struct {
    POLandscapeDecision decision;
    NSTimeInterval duration;
    BOOL shouldCommit;
} PODirectionResolverOutput;

NS_INLINE POLandscapeDecision POComputeLandscapeDecisionForBehavior(BOOL enabled,
                                                                  POLandscapeBehavior behavior,
                                                                  UIInterfaceOrientation sourceOrientation) {
    POLandscapeDecision decision;
    decision.visibility = POLandscapeVisibilityUnresolved;
    decision.sourceOrientation = sourceOrientation;
    decision.targetOrientation = UIInterfaceOrientationUnknown;
    if (!enabled) {
        decision.visibility = POLandscapeVisibilityDisabled;
        return decision;
    }
    if (!POIsConcreteInterfaceOrientation(sourceOrientation)) {
        return decision;
    }
    if (UIInterfaceOrientationIsLandscape(sourceOrientation) &&
        behavior == POLandscapeBehaviorHide) {
        decision.visibility = POLandscapeVisibilityBehaviorHidden;
        return decision;
    }

    decision.visibility = POLandscapeVisibilityVisible;
    decision.targetOrientation = sourceOrientation;
    if (UIInterfaceOrientationIsLandscape(sourceOrientation) &&
        behavior == POLandscapeBehaviorLock) {
        decision.targetOrientation = UIInterfaceOrientationPortrait;
    }
    return decision;
}

NS_INLINE PODirectionResolverOutput POResolveDirection(PODirectionResolverInput input) {
    UIInterfaceOrientation sourceOrientation = UIInterfaceOrientationUnknown;
    if (POIsConcreteInterfaceOrientation(input.sourceSceneOrientation)) {
        sourceOrientation = input.sourceSceneOrientation;
    } else if (input.sceneIsCurrent && POIsConcreteInterfaceOrientation(input.sceneOrientation)) {
        sourceOrientation = input.sceneOrientation;
    } else if (input.committedIsCurrent && POIsConcreteInterfaceOrientation(input.committedOrientation)) {
        sourceOrientation = input.committedOrientation;
    } else if (input.deviceForm == PODeviceFormPadRotatingSpringBoard &&
               POIsConcreteInterfaceOrientation(input.springBoardOrientation)) {
        sourceOrientation = input.springBoardOrientation;
    }

    PODirectionResolverOutput output;
    output.decision = POComputeLandscapeDecisionForBehavior(input.enabled, input.behavior, sourceOrientation);
    output.shouldCommit = output.decision.visibility == POLandscapeVisibilityVisible &&
        POIsConcreteInterfaceOrientation(output.decision.targetOrientation) &&
        output.decision.targetOrientation != input.windowAppliedOrientation;
    output.duration = 0;
    if (output.shouldCommit) {
        output.duration = input.requestedDuration > 0
            ? input.requestedDuration
            : MAX(0, input.fallbackDuration);
    }
    return output;
}
