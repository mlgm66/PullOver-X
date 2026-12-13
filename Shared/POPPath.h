//
//  POPPath.h
//  PullOver X
//

#import <Foundation/Foundation.h>

#if defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
#import <roothide.h>
#else
#import <rootless.h>
#endif

NS_ASSUME_NONNULL_BEGIN

NS_INLINE NSString * _Nullable POPPath(NSString *path) {
#if defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
    return jbroot(path);
#else
    return ROOT_PATH_NS(path);
#endif
}

NS_ASSUME_NONNULL_END
