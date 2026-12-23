#import "Tweak.h"

static CGFloat const LSNeedleScale = 0.86;
static CGFloat const LSDefaultNeedleRotation = M_PI_4;
static CLLocationDegrees const LSHeadingFilter = 2.0;
static NSTimeInterval const LSNeedleAnimationDuration = 0.25;

static BOOL LSIsValidSize(CGSize size) {
	return isfinite(size.width) && isfinite(size.height) && size.width > 0.0 && size.height > 0.0;
}

static UIImage *LSLoadImage(NSString *basename) {
	CGFloat scale = [UIScreen mainScreen].scale;
	NSString *suffix = (scale >= 3.0) ? @"@3x" : @"@2x";
	NSString *path = [NSString stringWithFormat:@"/var/jb/Library/Application Support/LiveSafariReborn/%@%@.png", basename, suffix];
	UIImage *image = [[UIImage alloc] initWithContentsOfFile:path];

	if (image && image.scale != scale) {
		UIImage *scaledImage = [[UIImage alloc] initWithCGImage:image.CGImage
													 scale:scale
											 orientation:image.imageOrientation];
		[image release];
		image = scaledImage;
	}

	return image;
}

static UIImage *LSBackgroundImage(void) {
	static UIImage *image = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		image = LSLoadImage(@"background");
	});
	return image;
}

static UIImage *LSNeedleImage(void) {
	static UIImage *image = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		image = LSLoadImage(@"needle");
	});
	return image;
}

static UIImage *LSRoundedImage(CGImageRef cgImage, CGSize size, CGFloat scale, CGFloat cornerRadius) {
	CALayer *layer = [CALayer layer];
	layer.frame = CGRectMake(0.0, 0.0, size.width, size.height);
	layer.contents = (id)cgImage;
	layer.masksToBounds = YES;
	layer.cornerCurve = kCACornerCurveContinuous;
	layer.cornerRadius = cornerRadius;

	UIGraphicsBeginImageContextWithOptions(size, NO, scale);
	[layer renderInContext:UIGraphicsGetCurrentContext()];
	UIImage *roundedImage = UIGraphicsGetImageFromCurrentImageContext();
	UIGraphicsEndImageContext();
	return roundedImage;
}

static CGAffineTransform LSNeedleTransform(CGFloat rotation) {
	return CGAffineTransformRotate(CGAffineTransformMakeScale(LSNeedleScale, LSNeedleScale), rotation);
}

static CGFloat LSRotationForHeading(CLLocationDegrees heading) {
	return -heading * M_PI / 180.0;
}

static CLLocationDegrees LSHeadingDifference(CLLocationDegrees first, CLLocationDegrees second) {
	CLLocationDegrees difference = fabs(first - second);
	return MIN(difference, 360.0 - difference);
}

@interface LSHeadingCoordinator : NSObject <CLLocationManagerDelegate> {
	CLLocationManager *_locationManager;
	NSHashTable *_subscribers;
	BOOL _isUpdating;
	BOOL _lowPowerModeEnabled;
	BOOL _snapNextHeading;
	CLLocationDegrees _lastHeading;
}
+ (instancetype)sharedCoordinator;
- (void)addSubscriber:(SBSafariIconImageView *)subscriber;
- (void)removeSubscriber:(SBSafariIconImageView *)subscriber;
- (void)powerStateDidChange:(NSNotification *)notification;
@end

@implementation LSHeadingCoordinator

+ (instancetype)sharedCoordinator {
	static LSHeadingCoordinator *coordinator = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		coordinator = [[self alloc] init];
	});
	return coordinator;
}

- (instancetype)init {
	self = [super init];
	if (self) {
		_subscribers = [[NSHashTable weakObjectsHashTable] retain];
		_locationManager = [[CLLocationManager alloc] init];
		_locationManager.delegate = self;
		_locationManager.headingFilter = LSHeadingFilter;
		_lowPowerModeEnabled = [NSProcessInfo processInfo].lowPowerModeEnabled;
		_lastHeading = -1.0;
		[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(powerStateDidChange:)
												 name:NSProcessInfoPowerStateDidChangeNotification
											  object:nil];
	}
	return self;
}

- (void)addSubscriber:(SBSafariIconImageView *)subscriber {
	if (!subscriber) return;

	[_subscribers addObject:subscriber];
	if (_lowPowerModeEnabled) {
		[subscriber ls_setRotationImmediately:LSDefaultNeedleRotation];
		return;
	}

	if (!_isUpdating && [CLLocationManager headingAvailable]) {
		_isUpdating = YES;
		[_locationManager startUpdatingHeading];
	}

	if (_lastHeading >= 0.0) {
		[subscriber ls_applyRotation:LSRotationForHeading(_lastHeading)];
	}
}

- (void)removeSubscriber:(SBSafariIconImageView *)subscriber {
	if (subscriber) [_subscribers removeObject:subscriber];

	if (_isUpdating && _subscribers.count == 0) {
		[_locationManager stopUpdatingHeading];
		_isUpdating = NO;
	}
}

- (void)powerStateDidChange:(NSNotification *)notification {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{
			[self powerStateDidChange:nil];
		});
		return;
	}

	BOOL enabled = [NSProcessInfo processInfo].lowPowerModeEnabled;
	if (_lowPowerModeEnabled == enabled) return;

	_lowPowerModeEnabled = enabled;
	_lastHeading = -1.0;
	if (enabled) {
		_snapNextHeading = NO;
		if (_isUpdating) {
			[_locationManager stopUpdatingHeading];
			_isUpdating = NO;
		}
		for (SBSafariIconImageView *subscriber in _subscribers.allObjects) {
			[subscriber ls_setRotationImmediately:LSDefaultNeedleRotation];
		}
	} else {
		_snapNextHeading = YES;
		if (_subscribers.count > 0 && [CLLocationManager headingAvailable]) {
			_isUpdating = YES;
			[_locationManager startUpdatingHeading];
		}
	}
}

- (void)locationManager:(CLLocationManager *)manager didUpdateHeading:(CLHeading *)newHeading {
	if (_lowPowerModeEnabled) return;

	CLLocationDegrees heading = newHeading.magneticHeading;
	if (newHeading.headingAccuracy < 0.0 || !isfinite(heading)) return;
	if (_lastHeading >= 0.0 && LSHeadingDifference(heading, _lastHeading) < LSHeadingFilter) return;

	_lastHeading = heading;
	CGFloat rotation = LSRotationForHeading(heading);
	for (SBSafariIconImageView *subscriber in _subscribers.allObjects) {
		if (_snapNextHeading) {
			[subscriber ls_setRotationImmediately:rotation];
		} else {
			[subscriber ls_applyRotation:rotation];
		}
	}
	_snapNextHeading = NO;
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
	if (error.code == kCLErrorDenied) {
		[_locationManager stopUpdatingHeading];
		_isUpdating = NO;
	}
}

- (BOOL)locationManagerShouldDisplayHeadingCalibration:(CLLocationManager *)manager {
	return NO;
}

@end

%subclass SBSafariIconImageView : SBLiveIconImageView

%property (nonatomic, retain) UIImageView *needle;
%property (nonatomic, retain) NSNumber *ls_pausedState;
%property (nonatomic, retain) UIImage *ls_cachedImage;
%property (nonatomic, retain) UIImage *ls_cachedOverlay;
%property (nonatomic, retain) NSNumber *ls_cachedCornerRadius;

- (UIImage *)squareContentsImage {
	UIImage *image = LSBackgroundImage();
	return image ?: %orig;
}

- (UIImage *)contentsImage {
	UIImage *image = LSBackgroundImage();
	if (!image) return %orig;

	CGSize size = image.size;
	if (!LSIsValidSize(size)) return %orig;

	CGFloat cornerRadius = self.continuousCornerRadius;
	CGSize boundsSize = self.bounds.size;
	BOOL hasValidBounds = LSIsValidSize(boundsSize);
	if (hasValidBounds) cornerRadius *= size.width / boundsSize.width;

	BOOL usesOverlay = [self respondsToSelector:@selector(_currentOverlayImage)];
	UIImage *overlayImage = usesOverlay ? [self _currentOverlayImage] : nil;

	// The corner radius and overlay change with layout, so only reuse an image made with the same ones.
	if (self.ls_cachedImage && self.ls_cachedOverlay == overlayImage && self.ls_cachedCornerRadius.doubleValue == cornerRadius) {
		return self.ls_cachedImage;
	}

	UIImage *result = nil;
	if (usesOverlay) {
		NSData *overlayData = overlayImage ? UIImageJPEGRepresentation(overlayImage, 1.0) : nil;
		UIImage *maskImage = overlayData ? [UIImage imageWithData:overlayData] : nil;
		if (!maskImage) return %orig;

		CGImageRef maskRef = maskImage.CGImage;
		CGImageRef mask = CGImageMaskCreate(CGImageGetWidth(maskRef),
											CGImageGetHeight(maskRef),
											CGImageGetBitsPerComponent(maskRef),
											CGImageGetBitsPerPixel(maskRef),
											CGImageGetBytesPerRow(maskRef),
											CGImageGetDataProvider(maskRef),
											NULL,
											false);
		CGImageRef masked = mask ? CGImageCreateWithMask(image.CGImage, mask) : nil;
		if (mask) CGImageRelease(mask);
		if (!masked) return %orig;

		result = LSRoundedImage(masked, size, image.scale, cornerRadius);
		if (!result) result = [UIImage imageWithCGImage:masked scale:image.scale orientation:image.imageOrientation];
		CGImageRelease(masked);
	} else {
		result = LSRoundedImage(image.CGImage, size, image.scale, cornerRadius) ?: image;
	}

	// Before layout the corner radius isn't final, so don't keep that image.
	if (hasValidBounds) {
		self.ls_cachedImage = result;
		self.ls_cachedOverlay = overlayImage;
		self.ls_cachedCornerRadius = [NSNumber numberWithDouble:cornerRadius];
	}
	return result;
}

- (void)setIcon:(id)icon location:(long long)location animated:(BOOL)animated {
	%orig;

	if (!self.needle) {
		UIImage *needleImage = LSNeedleImage();
		if (needleImage) {
			UIImageView *needleView = [[UIImageView alloc] initWithImage:needleImage];
			needleView.contentMode = UIViewContentModeScaleAspectFit;
			needleView.bounds = CGRectMake(0.0, 0.0, self.bounds.size.width, self.bounds.size.height);
			needleView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
			needleView.transform = LSNeedleTransform(LSDefaultNeedleRotation);
			self.needle = needleView;
			[needleView release];
			[self addSubview:self.needle];
		}
	}

	[self ls_updateSubscription];
}

- (void)layoutSubviews {
	%orig;
	CGFloat cornerRadius = self.continuousCornerRadius;
	if (isfinite(cornerRadius) && cornerRadius > 0.0) {
		self.layer.masksToBounds = YES;
		self.layer.cornerRadius = cornerRadius;
		self.layer.cornerCurve = kCACornerCurveContinuous;
	}

	if (!self.needle) return;

	CGRect needleBounds = CGRectMake(0.0, 0.0, self.bounds.size.width, self.bounds.size.height);
	CGPoint needleCenter = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
	if (!CGRectEqualToRect(self.needle.bounds, needleBounds)) self.needle.bounds = needleBounds;
	if (!CGPointEqualToPoint(self.needle.center, needleCenter)) self.needle.center = needleCenter;
}

- (void)didMoveToWindow {
	%orig;
	[self ls_updateSubscription];
}

- (void)setPaused:(BOOL)paused {
	%orig;
	self.ls_pausedState = [NSNumber numberWithBool:paused];
	[self ls_updateSubscription];
}

- (void)updateAnimatingState {
	%orig;
	[self ls_updateSubscription];
}

- (void)prepareForReuse {
	[[LSHeadingCoordinator sharedCoordinator] removeSubscriber:self];
	%orig;
}

%new
- (void)ls_updateSubscription {
	LSHeadingCoordinator *coordinator = [LSHeadingCoordinator sharedCoordinator];
	if (self.window && !self.ls_pausedState.boolValue && [self isAnimationAllowed]) {
		[coordinator addSubscriber:self];
	} else {
		[coordinator removeSubscriber:self];
	}
}

%new
- (void)ls_applyRotation:(CGFloat)rotation {
	if (!self.needle || ![self isAnimationAllowed]) return;

	CGAffineTransform transform = LSNeedleTransform(rotation);
	if (CGAffineTransformEqualToTransform(self.needle.transform, transform)) return;

	// UIKit blends overlapping animations, so the needle keeps its speed between heading updates.
	[UIView animateWithDuration:LSNeedleAnimationDuration
						  delay:0.0
						options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseInOut
					 animations:^{
		self.needle.transform = transform;
	} completion:nil];
}

%new
- (void)ls_setRotationImmediately:(CGFloat)rotation {
	if (!self.needle) return;

	[self.needle.layer removeAllAnimations];
	[UIView performWithoutAnimation:^{
		self.needle.transform = LSNeedleTransform(rotation);
	}];
}

- (void)dealloc {
	[[LSHeadingCoordinator sharedCoordinator] removeSubscriber:self];
	self.needle = nil;
	self.ls_pausedState = nil;
	self.ls_cachedImage = nil;
	self.ls_cachedOverlay = nil;
	self.ls_cachedCornerRadius = nil;
	%orig;
}

%end

%hook SBIcon

- (Class)iconImageViewClassForLocation:(long long)location {
	if ([[self leafIdentifier] isEqualToString:@"com.apple.mobilesafari"]) {
		return %c(SBSafariIconImageView);
	}
	return %orig;
}

%end
