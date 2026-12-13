#import <UIKit/UIKit.h>

NS_INLINE BOOL POIsConcreteInterfaceOrientation(UIInterfaceOrientation orientation) {
    return orientation == UIInterfaceOrientationPortrait ||
        orientation == UIInterfaceOrientationPortraitUpsideDown ||
        orientation == UIInterfaceOrientationLandscapeLeft ||
        orientation == UIInterfaceOrientationLandscapeRight;
}

NS_INLINE BOOL POOrientationCategoriesMatch(UIInterfaceOrientation lhs, UIInterfaceOrientation rhs) {
    if (!POIsConcreteInterfaceOrientation(lhs) || !POIsConcreteInterfaceOrientation(rhs)) {
        return NO;
    }
    return UIInterfaceOrientationIsLandscape(lhs) == UIInterfaceOrientationIsLandscape(rhs);
}

NS_INLINE BOOL POOrientationMaskContainsOrientation(UIInterfaceOrientationMask mask,
                                                 UIInterfaceOrientation orientation) {
    if (!POIsConcreteInterfaceOrientation(orientation)) {
        return NO;
    }
    return (mask & (1UL << (NSUInteger)orientation)) != 0;
}

NS_INLINE UIInterfaceOrientation POHostedOrientation(UIInterfaceOrientationMask mask, UIInterfaceOrientation system) {
    if (mask & UIInterfaceOrientationMaskPortrait) return UIInterfaceOrientationPortrait;
    if (mask & UIInterfaceOrientationMaskPortraitUpsideDown) return UIInterfaceOrientationPortraitUpsideDown;
    if (UIInterfaceOrientationIsLandscape(system) && POOrientationMaskContainsOrientation(mask, system)) return system;
    if (mask & UIInterfaceOrientationMaskLandscapeRight) return UIInterfaceOrientationLandscapeRight;
    if (mask & UIInterfaceOrientationMaskLandscapeLeft) return UIInterfaceOrientationLandscapeLeft;
    return UIInterfaceOrientationPortrait;
}

NS_INLINE BOOL POConsumesCardMargin(CGRect card, CGRect shadow, CGPoint point) {
    return CGRectContainsPoint(shadow, point) && !CGRectContainsPoint(card, point);
}

NS_INLINE BOOL POCanBridgeRotation(NSInteger majorVersion, BOOL presenting, BOOL visible,
                                    NSString *presented, NSString *active) {
    return majorVersion >= 26 && presenting && visible && presented.length && [presented isEqualToString:active];
}

typedef struct {
    UIInterfaceOrientation cardOrientation;
    CGSize nativePortraitSize;
    CGSize portraitViewport;
} POWindowGeometry;

NS_INLINE CGSize POCanvasInOrientation(CGSize portrait, UIInterfaceOrientation orientation) {
    return UIInterfaceOrientationIsLandscape(orientation) ? CGSizeMake(portrait.height, portrait.width) : portrait;
}

NS_INLINE POWindowGeometry POWindowGeometryMake(CGSize shell, CGSize screen, UIInterfaceOrientation card, NSString *preset) {
    CGSize portrait = CGSizeMake(MIN(screen.width, screen.height), MAX(screen.width, screen.height));
    POWindowGeometry geometry = { card, portrait, CGSizeZero };
    if (shell.width <= shell.height || !UIInterfaceOrientationIsPortrait(card)) return geometry;

    CGFloat aspect;
    if ([preset isEqualToString:@"9:16"]) aspect = 9.0 / 16.0;
    else if ([preset isEqualToString:@"3:4"]) aspect = 3.0 / 4.0;
    else return geometry;

    CGFloat width = MIN(portrait.width, portrait.height * aspect);
    geometry.portraitViewport = CGSizeMake(width, width / aspect);
    return geometry;
}

NS_INLINE CGSize POVisibleCanvas(POWindowGeometry geometry, UIInterfaceOrientation orientation) {
    CGSize portrait = geometry.portraitViewport.width > 0 ? geometry.portraitViewport : geometry.nativePortraitSize;
    return POCanvasInOrientation(portrait, orientation);
}

NS_INLINE CGSize POSceneCanvas(POWindowGeometry geometry, UIInterfaceOrientation orientation, UIEdgeInsets insets) {
    CGSize portrait = POVisibleCanvas(geometry, UIInterfaceOrientationPortrait);
    if (geometry.portraitViewport.width > 0) portrait.height += insets.top + insets.bottom;
    return POCanvasInOrientation(portrait, orientation);
}

NS_INLINE CGFloat POOrientationAngle(UIInterfaceOrientation orientation) {
    switch (orientation) {
        case UIInterfaceOrientationLandscapeLeft: return (CGFloat)M_PI_2;
        case UIInterfaceOrientationLandscapeRight: return (CGFloat)-M_PI_2;
        case UIInterfaceOrientationPortraitUpsideDown: return (CGFloat)M_PI;
        default: return 0;
    }
}

typedef struct {
    CGPoint center;
    CGAffineTransform transform;
} POSurfacePlacement;

NS_INLINE POSurfacePlacement POPlaceSurface(CGRect card, CGSize source, UIInterfaceOrientation from,
                                             UIInterfaceOrientation to, CGSize viewport, UIEdgeInsets insets, BOOL mirrored) {
    BOOL swap = UIInterfaceOrientationIsLandscape(from) != UIInterfaceOrientationIsLandscape(to);
    CGSize displayed = swap ? CGSizeMake(source.height, source.width) : source;
    BOOL crop = UIInterfaceOrientationIsPortrait(to) && viewport.width > 0 &&
        fabs(displayed.width - viewport.width) <= 0.5 &&
        fabs(displayed.height - viewport.height - insets.top - insets.bottom) <= 0.5;
    CGSize visible = crop ? viewport : displayed;
    CGFloat scale = MIN(card.size.width / MAX(1, visible.width), card.size.height / MAX(1, visible.height));
    CGFloat angle = POOrientationAngle(to) - POOrientationAngle(from);
    CGAffineTransform transform = CGAffineTransformScale(CGAffineTransformMakeRotation(angle), scale, scale);
    if (mirrored) transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(-1, 1));
    CGPoint center = CGPointMake(CGRectGetMidX(card), CGRectGetMidY(card));
    if (crop) center.y += (insets.bottom - insets.top) * scale / 2;
    POSurfacePlacement placement = { center, transform };
    return placement;
}
