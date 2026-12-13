#import "POQuickSwitchMenuBackgroundView.h"

@implementation POQuickSwitchMenuBackgroundView

-(instancetype)initWithCornerRadius:(CGFloat)cornerRadius{
    self = [super initWithEffect:nil];
    if (self) {
        self.userInteractionEnabled = NO;
        if (@available(iOS 26.0, *)) {
            self.cornerConfiguration = [UICornerConfiguration
                configurationWithUniformRadius:[UICornerRadius fixedRadius:cornerRadius]];
        } else {
            self.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
            self.layer.cornerRadius = cornerRadius;
            self.layer.cornerCurve = kCACornerCurveContinuous;
            self.clipsToBounds = YES;
        }
    }
    return self;
}

-(void)presentInMenu:(UIView *)menu{
    if (@available(iOS 26.0, *)) {
        menu.alpha = 1;
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        [UIView animateWithDuration:0.12 animations:^{
            self.effect = effect;
        }];
    } else {
        menu.alpha = 0;
        [UIView animateWithDuration:0.12 animations:^{
            menu.alpha = 1;
        }];
    }
}

-(void)clearGlassEffect{
    if (@available(iOS 26.0, *)) {
        self.effect = nil;
    }
}

@end
