//
//  POQuickSwitchMetrics.h
//  PullOverX
//

#import <UIKit/UIKit.h>

typedef struct {
    CGFloat menuThickness;
    CGFloat slotStride;
    CGFloat iconSize;
    CGFloat selectionTileSize;
    CGFloat edgePadding;
    CGFloat menuCornerRadius;
    CGFloat selectionTileCornerRadius;
    CGFloat horizontalSelectionLift;
} POQuickSwitchMenuMetrics;

NS_INLINE POQuickSwitchMenuMetrics POQuickSwitchMetricsForDevice(void) {
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        return (POQuickSwitchMenuMetrics){
            .menuThickness = 64.0,
            .slotStride = 52.0,
            .iconSize = 40.0,
            .selectionTileSize = 50.0,
            .edgePadding = 6.0,
            .menuCornerRadius = 15.0,
            .selectionTileCornerRadius = 12.5,
            .horizontalSelectionLift = 60.0,
        };
    }

    return (POQuickSwitchMenuMetrics){
        .menuThickness = 50.0,
        .slotStride = 41.0,
        .iconSize = 32.0,
        .selectionTileSize = 40.0,
        .edgePadding = 4.5,
        .menuCornerRadius = 12.0,
        .selectionTileCornerRadius = 10.0,
        .horizontalSelectionLift = 48.0,
    };
}
