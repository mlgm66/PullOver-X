//
//  POLocalization.h
//  PullOver X
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSBundle * _Nullable POLocalizationBundle(void);

NSString *POLocalizedString(NSString *key, NSString *table);

NS_ASSUME_NONNULL_END
