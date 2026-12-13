#import <UIKit/UIKit.h>

@interface POQuickSwitchMenuBackgroundView : UIVisualEffectView
-(instancetype)initWithCornerRadius:(CGFloat)cornerRadius;
-(void)presentInMenu:(UIView *)menu;
-(void)clearGlassEffect;
@end
