#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>

@interface SBIcon : NSObject
- (id)leafIdentifier;
@end

@interface SBIconImageView : UIView
@property (nonatomic, readonly) double continuousCornerRadius; 
- (UIImage *)_currentOverlayImage;
@end

@interface SBLiveIconImageView : SBIconImageView
- (BOOL)isAnimationAllowed;
@end

@interface SBSafariIconImageView : SBLiveIconImageView
@property (nonatomic, retain) UIImageView *needle;
@property (nonatomic, retain) NSNumber *ls_pausedState;
@property (nonatomic, retain) UIImage *ls_cachedImage;
@property (nonatomic, retain) UIImage *ls_cachedOverlay;
@property (nonatomic, retain) NSNumber *ls_cachedCornerRadius;
- (void)ls_updateSubscription;
- (void)ls_applyRotation:(CGFloat)rotation;
- (void)ls_setRotationImmediately:(CGFloat)rotation;
@end
