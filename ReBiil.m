// ReBiil v0.4.1 — Bilibili 9.4.0 (90400100). Liquid Glass presentation.
// Keep native controls, callbacks, and refresh ownership with the app.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <string.h>
#import "Geometry.h"

static NSString *const RBHomeClass      = @"_TtC10BBListHome18HomeViewController";
static NSString *const RBSearchClass    = @"_TtC10BBListHome13SearchControl";
static NSString *const RBMoreClass      = @"_TtC10BBListHome14MoreActionView";
static NSString *const RBBackground     = @"_TtC10BBListHome20TabBarBackgroundView";

static const void *RBAppliedTopInsetKey = &RBAppliedTopInsetKey;
static const void *RBOrigBgColorKey     = &RBOrigBgColorKey;
static const void *RBOrigOpaqueKey      = &RBOrigOpaqueKey;


@protocol RBBar <NSObject>
@optional
- (NSArray *)items;
- (NSInteger)selectIndex;
- (UIView *)topLine;
- (UIImageView *)bgImgView;
- (void)itemClick:(UIControl *)item;
@end

// MARK: - Safe Runtime & Subclass-Scoped Swizzle Helpers

static Class RBClass(NSString *name) {
    Class c = objc_lookUpClass(name.UTF8String);
    if (c) return c;
    if ([name isEqualToString:RBHomeClass])   return NSClassFromString(@"BBListHome.HomeViewController");
    if ([name isEqualToString:RBSearchClass]) return NSClassFromString(@"BBListHome.SearchControl");
    if ([name isEqualToString:RBMoreClass])   return NSClassFromString(@"BBListHome.MoreActionView");
    if ([name isEqualToString:RBBackground])  return NSClassFromString(@"BBListHome.TabBarBackgroundView");
    return NSClassFromString(name);
}

static BOOL RBKind(id obj, NSString *name) {
    Class c = RBClass(name);
    return c && [obj isKindOfClass:c];
}

// Safely hook an instance method ONLY on `cls` without ever mutating a superclass (UIView/UIViewController).
static BOOL RBHookMethodSafe(Class cls, SEL sel, IMP hookIMP, IMP *outOrig) {
    if (!cls || !sel || !hookIMP || !outOrig) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    const char *types = method_getTypeEncoding(m);
    IMP orig = method_getImplementation(m);
    if (orig == hookIMP) return YES;
    *outOrig = orig;
    if (class_addMethod(cls, sel, hookIMP, types)) {
        return YES;
    }
    method_setImplementation(m, hookIMP);
    return YES;
}

static id RBObject(id host, NSString *key) {
    if (!host) return nil;
    SEL sel = NSSelectorFromString(key);
    if (![host respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod([host class], sel);
    if (!m || method_getTypeEncoding(m)[0] != '@' || method_getNumberOfArguments(m) != 2) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(host, sel);
}

static NSInteger RBInteger(id host, NSString *key, NSInteger fallback) {
    if (!host) return fallback;
    SEL sel = NSSelectorFromString(key);
    if (![host respondsToSelector:sel]) return fallback;
    Method m = class_getInstanceMethod([host class], sel);
    if (!m || method_getNumberOfArguments(m) != 2) return fallback;
    const char *enc = method_getTypeEncoding(m);
    if (!enc) return fallback;
    if (enc[0] == 'q' || enc[0] == 'l') return ((NSInteger (*)(id, SEL))objc_msgSend)(host, sel);
    if (enc[0] == 'i') return (NSInteger)((int (*)(id, SEL))objc_msgSend)(host, sel);
    if (enc[0] == 'Q' || enc[0] == 'L') return (NSInteger)((NSUInteger (*)(id, SEL))objc_msgSend)(host, sel);
    return fallback;
}

static UIView *RBFind(UIView *root, Class target, int depth) {
    if (!root || !target || depth < 0) return nil;
    if ([root isKindOfClass:target]) return root;
    if ([root isKindOfClass:UICollectionView.class] || [root isKindOfClass:UITableView.class]) return nil;
    for (UIView *v in root.subviews) {
        UIView *result = RBFind(v, target, depth - 1);
        if (result) return result;
    }
    return nil;
}

static void RBCollectScrollViews(UIView *root, int depth, NSMutableArray<UIScrollView *> *out) {
    if (!root || depth < 0) return;
    if ([root isKindOfClass:UICollectionView.class] || [root isKindOfClass:UITableView.class]) {
        [out addObject:(UIScrollView *)root];
        return;
    }
    for (UIView *v in root.subviews) {
        RBCollectScrollViews(v, depth - 1, out);
    }
}

// If the full subtree cannot be checked, leave it visible.
static BOOL RBContainsInteractiveControl(UIView *v, unsigned depth) {
    if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class] ||
        [v isKindOfClass:UIScrollView.class] || v.gestureRecognizers.count || v.isAccessibilityElement) return YES;
    for (UIView *sub in v.subviews) {
        if (!depth || RBContainsInteractiveControl(sub, depth - 1)) return YES;
    }
    return NO;
}

static UIControl *RBMoreButton(UIView *more, const char *name) {
    if (!RBKind(more, RBMoreClass)) return nil;
    Ivar field = class_getInstanceVariable(more.class, name);
    id button = field ? object_getIvar(more, field) : nil;
    return ([button isKindOfClass:UIControl.class] && [button isDescendantOfView:more]) ? button : nil;
}

static UIControlEvents RBActionEvent(UIControl *button) {
    if (!button || !button.enabled || !button.userInteractionEnabled) return 0;
    UIControlEvents events = button.allControlEvents;
    if (events & UIControlEventTouchUpInside) return UIControlEventTouchUpInside;
    if (events & UIControlEventPrimaryActionTriggered) return UIControlEventPrimaryActionTriggered;
    return 0;
}

// Crash-proof tap gesture dispatcher: prefers selectors, validates arity <= 3, uses memcpy for ivars.
static BOOL RBFireTapGesturesInView(UIView *view, int depth) {
    if (!view || depth < 0) return NO;
    @try {
        for (UIGestureRecognizer *gr in view.gestureRecognizers) {
            if (!gr.enabled || ![gr isKindOfClass:UITapGestureRecognizer.class]) continue;
            Ivar targetsIvar = class_getInstanceVariable(UIGestureRecognizer.class, "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(gr, targetsIvar);
            if (![targets isKindOfClass:NSArray.class]) continue;
            BOOL fired = NO;
            for (id pair in (NSArray *)targets) {
                id target = nil;
                SEL action = NULL;
                SEL targetSel = NSSelectorFromString(@"target");
                SEL actionSel = NSSelectorFromString(@"action");
                if ([pair respondsToSelector:targetSel]) {
                    target = ((id (*)(id, SEL))objc_msgSend)(pair, targetSel);
                } else {
                    Ivar tIvar = class_getInstanceVariable([pair class], "_target");
                    if (tIvar) target = object_getIvar(pair, tIvar);
                }
                if ([pair respondsToSelector:actionSel]) {
                    action = ((SEL (*)(id, SEL))objc_msgSend)(pair, actionSel);
                } else {
                    Ivar aIvar = class_getInstanceVariable([pair class], "_action");
                    if (aIvar) {
                        ptrdiff_t offset = ivar_getOffset(aIvar);
                        memcpy(&action, (const char *)(__bridge const void *)pair + offset, sizeof(SEL));
                    }
                }
                if (!target || !action || !sel_getName(action) || ![target respondsToSelector:action]) continue;
                Method m = class_getInstanceMethod([target class], action);
                unsigned int nargs = m ? method_getNumberOfArguments(m) : 0;
                if (nargs == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, action);
                    fired = YES;
                } else if (nargs == 3) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                    fired = YES;
                }
            }
            if (fired) return YES;
        }
    } @catch (__unused NSException *e) {
        return NO;
    }
    for (UIView *sub in view.subviews) {
        if (RBFireTapGesturesInView(sub, depth - 1)) return YES;
    }
    return NO;
}

static BOOL RBTriggerControl(UIControl *control) {
    if (!control || !control.window) return NO;
    UIControlEvents event = RBActionEvent(control);
    if (event) {
        [control sendActionsForControlEvents:event];
        return YES;
    }
    if (RBFireTapGesturesInView(control, 3)) return YES;
    if ([control accessibilityActivate]) return YES;
    return NO;
}

// Exclude video players, live rooms, and camera/scanner controllers from generic chrome styling.
static BOOL RBIsMediaOrExcludedVC(UIViewController *vc) {
    if (!vc) return YES;
    NSString *name = NSStringFromClass(vc.class);
    if (!name.length) return NO;
    return [name rangeOfString:@"Player" options:NSCaseInsensitiveSearch].location != NSNotFound ||
           [name rangeOfString:@"LiveRoom" options:NSCaseInsensitiveSearch].location != NSNotFound ||
           [name rangeOfString:@"VideoDetail" options:NSCaseInsensitiveSearch].location != NSNotFound ||
           [name rangeOfString:@"Camera" options:NSCaseInsensitiveSearch].location != NSNotFound ||
           [name rangeOfString:@"Scan" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

// MARK: - NewBi Design Tokens (Theme.swift parity)

static BOOL RBIsIOS26OrLater(void) {
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26;
}

static UIColor *RBAccentPink(void) {
    return [UIColor colorWithRed:0xFB / 255.0 green:0x72 / 255.0 blue:0x99 / 255.0 alpha:1.0];
}

// Matches NewBi Theme.swift accentText(_:): darken 28% in light mode for >=4.5:1 contrast.
static UIColor *RBAccentTextColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) return RBAccentPink();
        return [UIColor colorWithRed:(0xFB / 255.0) * 0.72
                               green:(0x72 / 255.0) * 0.72
                                blue:(0x99 / 255.0) * 0.72
                               alpha:1.0];
    }];
}

static UIColor *RBChannelLensColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        CGFloat a = (tc.userInterfaceStyle == UIUserInterfaceStyleDark) ? 0.24 : 0.16;
        return [RBAccentPink() colorWithAlphaComponent:a];
    }];
}

// Matches NewBi Theme.swift --sel: light black 6%, dark white 16%.
static UIColor *RBSelectionColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.16]
            : [UIColor colorWithWhite:0.0 alpha:0.06];
    }];
}

// Matches NewBi Theme.swift --fg2.
static UIColor *RBSecondaryTextColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:235.0 / 255.0 green:235.0 / 255.0 blue:245.0 / 255.0 alpha:0.65]
            : [UIColor colorWithRed:60.0 / 255.0  green:60.0 / 255.0  blue:67.0 / 255.0  alpha:0.78];
    }];
}

static UIColor *RBFallbackBorderColor(UITraitCollection *tc) {
    return tc.userInterfaceStyle == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:1.0 alpha:0.18]
        : [UIColor colorWithWhite:1.0 alpha:0.58];
}

// MARK: - Liquid Glass Components (iOS 26+ Native + Auto-Adaptive Pre-26 Fallback)

static BOOL RBApplyCapsuleCornerConfig(UIView *view) {
    Class cfgClass = NSClassFromString(@"UICornerConfiguration");
    SEL capSel = NSSelectorFromString(@"capsuleConfiguration");
    SEL setSel = NSSelectorFromString(@"setCornerConfiguration:");
    if (cfgClass && [cfgClass respondsToSelector:capSel] && [view respondsToSelector:setSel]) {
        id cfg = ((id (*)(id, SEL))objc_msgSend)(cfgClass, capSel);
        if (cfg) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, setSel, cfg);
            return YES;
        }
    }
    return NO;
}

static UIVisualEffect *RBMakeGlassEffect(BOOL interactive) {
    if (RBIsIOS26OrLater() && !UIAccessibilityIsReduceTransparencyEnabled()) {
        Class glassClass = NSClassFromString(@"UIGlassEffect");
        SEL styleSel = NSSelectorFromString(@"effectWithStyle:");
        if (glassClass && [glassClass isSubclassOfClass:UIVisualEffect.class] && [glassClass respondsToSelector:styleSel]) {
            id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassClass, styleSel, 0);
            if (effect && interactive) {
                SEL interSel = NSSelectorFromString(@"setInteractive:");
                if ([effect respondsToSelector:interSel]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interSel, YES);
                }
            }
            if (effect) return effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
}

static BOOL RBUsingNativeGlass(UIVisualEffectView *v) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    return glassClass && [v.effect isKindOfClass:glassClass];
}

@interface RBGlassEffectView : UIVisualEffectView
@end

@implementation RBGlassEffectView
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (!RBUsingNativeGlass(self) &&
        self.traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle) {
        self.layer.borderColor = RBFallbackBorderColor(self.traitCollection).CGColor;
    }
}
@end

static UIVisualEffectView *RBCreateGlassView(BOOL interactive, BOOL userInteraction) {
    UIVisualEffect *effect = RBMakeGlassEffect(interactive);
    RBGlassEffectView *v = [[RBGlassEffectView alloc] initWithEffect:effect];
    v.userInteractionEnabled = userInteraction;
    v.accessibilityElementsHidden = !userInteraction;
    v.backgroundColor = UIColor.clearColor;
    v.contentView.backgroundColor = UIColor.clearColor;
    if (RBUsingNativeGlass(v)) {
        RBApplyCapsuleCornerConfig(v);
        v.clipsToBounds = NO;
        v.layer.borderWidth = 0;
    } else {
        v.layer.cornerCurve = kCACornerCurveContinuous;
        v.clipsToBounds = YES;
        v.layer.borderWidth = 0.5;
        v.layer.borderColor = RBFallbackBorderColor(v.traitCollection).CGColor;
    }
    return v;
}

// Pass-through container that wraps sibling glass views in UIGlassContainerEffect on iOS 26+.
@interface RBGlassContainerView : UIView
@property (nonatomic, strong) UIVisualEffectView *effectContainer;
@property (nonatomic, readonly) UIView *glassContentView;
- (instancetype)initWithSpacing:(CGFloat)spacing;
@end

@implementation RBGlassContainerView
- (instancetype)initWithSpacing:(CGFloat)spacing {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    if (RBIsIOS26OrLater() && !UIAccessibilityIsReduceTransparencyEnabled()) {
        Class containerClass = NSClassFromString(@"UIGlassContainerEffect");
        if (containerClass && [containerClass isSubclassOfClass:UIVisualEffect.class]) {
            id effect = [[containerClass alloc] init];
            SEL spacingSel = NSSelectorFromString(@"setSpacing:");
            if ([effect respondsToSelector:spacingSel]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(effect, spacingSel, spacing);
            }
            _effectContainer = [[UIVisualEffectView alloc] initWithEffect:effect];
            _effectContainer.backgroundColor = UIColor.clearColor;
            _effectContainer.clipsToBounds = NO;
            _effectContainer.userInteractionEnabled = YES;
            [self addSubview:_effectContainer];
        }
    }
    return self;
}
- (UIView *)glassContentView {
    return _effectContainer ? _effectContainer.contentView : self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (_effectContainer && !CGRectEqualToRect(_effectContainer.frame, self.bounds)) {
        _effectContainer.frame = self.bounds;
    }
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == _effectContainer || hit == _effectContainer.contentView) {
        return nil;
    }
    return hit;
}
@end

// Soft progressive frosted blur placed directly above the scrolling pager (below Avatar/Messages & top glass).
@interface RBTopBlurBackdrop : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) CAGradientLayer *fadeMask;
@end

@implementation RBTopBlurBackdrop
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.backgroundColor = UIColor.clearColor;
    _blurView = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    _blurView.userInteractionEnabled = NO;
    _blurView.alpha = 0.88;
    [self addSubview:_blurView];

    _fadeMask = [CAGradientLayer layer];
    _fadeMask.startPoint = CGPointMake(0.5, 0.0);
    _fadeMask.endPoint   = CGPointMake(0.5, 1.0);
    _fadeMask.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0.78].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0.0].CGColor
    ];
    _fadeMask.locations = @[@0.0, @0.68, @1.0];
    _blurView.layer.mask = _fadeMask;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _blurView.frame = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fadeMask.frame = _blurView.bounds;
    [CATransaction commit];
}
@end

// Matches NewBi PressableStyle: 0.95 scale + subtle highlight in 180ms.
@interface RBPressableButton : UIButton
@end

@implementation RBPressableButton
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.18 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.95, 0.95) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.85 : 1.0;
    } completion:nil];
}
@end

static void RBPlace(UIView *v, CGRect r) {
    if (!v) return;
    if (!CGRectEqualToRect(v.frame, r)) v.frame = r;
}

static void RBCapsule(UIView *v, CGRect r) {
    if (!v) return;
    RBPlace(v, r);
    if ([v isKindOfClass:UIVisualEffectView.class] && RBUsingNativeGlass((UIVisualEffectView *)v)) {
        return;
    }
    CGFloat radius = r.size.height * 0.5;
    if (fabs(v.layer.cornerRadius - radius) > 0.25) {
        v.layer.cornerRadius = radius;
    }
}

static void RBSpringLens(UIView *lens, CGRect target, BOOL animated) {
    if (!lens || CGRectEqualToRect(lens.frame, target)) return;
    BOOL run = animated && !CGRectIsEmpty(lens.frame) && !UIAccessibilityIsReduceMotionEnabled();
    if (!run) {
        RBCapsule(lens, target);
        return;
    }
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        RBCapsule(lens, target);
    } completion:nil];
}

// Enable iOS 26 soft scroll edge effects (top & optionally bottom) on UIScrollView.
static void RBApplySoftEdgeEffect(UIScrollView *sv, BOOL includeTop) {
    if (!sv || !RBIsIOS26OrLater()) return;
    Class styleClass = NSClassFromString(@"UIScrollEdgeEffectStyle");
    SEL softSel = NSSelectorFromString(@"softStyle");
    SEL setStyleSel = NSSelectorFromString(@"setStyle:");
    if (!styleClass || ![styleClass respondsToSelector:softSel]) return;
    id soft = ((id (*)(id, SEL))objc_msgSend)(styleClass, softSel);
    if (!soft) return;

    SEL topEdgeSel = NSSelectorFromString(@"topEdgeEffect");
    if (includeTop && [sv respondsToSelector:topEdgeSel]) {
        id edge = ((id (*)(id, SEL))objc_msgSend)(sv, topEdgeSel);
        if (edge && [edge respondsToSelector:setStyleSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(edge, setStyleSel, soft);
        }
    }
    {
        SEL bottomEdgeSel = NSSelectorFromString(@"bottomEdgeEffect");
        if ([sv respondsToSelector:bottomEdgeSel]) {
            id edge = ((id (*)(id, SEL))objc_msgSend)(sv, bottomEdgeSel);
            if (edge && [edge respondsToSelector:setStyleSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(edge, setStyleSel, soft);
            }
        }
    }
}

// Keep each override on the item that owns the screen. A pushed player,
// a sibling tab, and an interactive pop never inherit a mutated shared bar.
static UINavigationBarAppearance *RBClearAppearance(UINavigationBarAppearance *source) {
    UINavigationBarAppearance *look = [source copy] ?: [UINavigationBarAppearance new];
    look.backgroundImage = nil;
    look.backgroundEffect = nil;
    look.backgroundColor = UIColor.clearColor;
    look.shadowImage = nil;
    look.shadowColor = UIColor.clearColor;
    return look;
}

@interface RBPageAppearance : NSObject
@property (nonatomic, weak) UINavigationItem *item;
@property (nonatomic, weak) UINavigationBar *bar;
@property (nonatomic, strong) UINavigationBarAppearance *standard, *compact, *edge, *compactEdge;
@property (nonatomic, strong) UINavigationBarAppearance *ownStandard, *ownCompact, *ownEdge, *ownCompactEdge;
- (void)updateBar:(UINavigationBar *)bar item:(UINavigationItem *)item;
- (void)restore;
@end

@implementation RBPageAppearance
- (void)restore {
    UINavigationItem *item = _item;
    if (item) {
        if (_ownStandard && item.standardAppearance == _ownStandard) item.standardAppearance = _standard;
        if (_ownCompact && item.compactAppearance == _ownCompact) item.compactAppearance = _compact;
        if (_ownEdge && item.scrollEdgeAppearance == _ownEdge) item.scrollEdgeAppearance = _edge;
        if (_ownCompactEdge && item.compactScrollEdgeAppearance == _ownCompactEdge)
            item.compactScrollEdgeAppearance = _compactEdge;
    }
    _item = nil;
    _bar = nil;
    _standard = _compact = _edge = _compactEdge = nil;
    _ownStandard = _ownCompact = _ownEdge = _ownCompactEdge = nil;
}

- (void)updateBar:(UINavigationBar *)bar item:(UINavigationItem *)item {
    if (!bar || !item || bar.hidden || !bar.window || bar.topItem != item) {
        [self restore];
        return;
    }
    if (_bar == bar && _item == item &&
        item.standardAppearance == _ownStandard && item.compactAppearance == _ownCompact &&
        item.scrollEdgeAppearance == _ownEdge && item.compactScrollEdgeAppearance == _ownCompactEdge) return;
    [self restore];
    _bar = bar;
    _item = item;
    _standard = item.standardAppearance;
    _compact = item.compactAppearance;
    _edge = item.scrollEdgeAppearance;
    _compactEdge = item.compactScrollEdgeAppearance;
    UINavigationBarAppearance *standard = _standard ?: bar.standardAppearance;
    UINavigationBarAppearance *compact = _compact ?: bar.compactAppearance ?: standard;
    UINavigationBarAppearance *edge = _edge ?: bar.scrollEdgeAppearance;
    UINavigationBarAppearance *compactEdge = _compactEdge ?: bar.compactScrollEdgeAppearance ?: edge ?: compact;
    item.standardAppearance = RBClearAppearance(standard);
    item.compactAppearance = RBClearAppearance(compact);
    item.scrollEdgeAppearance = RBClearAppearance(edge ?: standard);
    item.compactScrollEdgeAppearance = RBClearAppearance(compactEdge);
    // UIKit copies appearances on assignment. Record the installed objects,
    // so that a subsequent app override always wins when we leave the page.
    _ownStandard = item.standardAppearance;
    _ownCompact = item.compactAppearance;
    _ownEdge = item.scrollEdgeAppearance;
    _ownCompactEdge = item.compactScrollEdgeAppearance;
}
@end

static void RBMakeViewTransparent(UIView *v, NSHashTable<UIView *> *tracked) {
    if (!v) return;
    if (!objc_getAssociatedObject(v, RBOrigBgColorKey)) {
        objc_setAssociatedObject(v, RBOrigBgColorKey, v.backgroundColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, RBOrigOpaqueKey, @(v.opaque), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tracked addObject:v];
    }
    if (v.backgroundColor && ![v.backgroundColor isEqual:UIColor.clearColor]) {
        v.backgroundColor = UIColor.clearColor;
    }
    if (v.opaque) v.opaque = NO;
}

static void RBRestoreTransparentViews(NSHashTable<UIView *> *tracked) {
    for (UIView *v in tracked.allObjects) {
        id saved = objc_getAssociatedObject(v, RBOrigBgColorKey);
        if (saved) {
            v.backgroundColor = (saved == (id)NSNull.null) ? nil : (UIColor *)saved;
            objc_setAssociatedObject(v, RBOrigBgColorKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
        NSNumber *op = objc_getAssociatedObject(v, RBOrigOpaqueKey);
        if (op) {
            v.opaque = op.boolValue;
            objc_setAssociatedObject(v, RBOrigOpaqueKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    [tracked removeAllObjects];
}

// Frame tracker WITHOUT mutating bounds.origin (prevents hit-test & subview corruption).
@interface RBFrameTracker : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) CGRect original;
@property (nonatomic) CGRect applied;
@property (nonatomic) BOOL hasApplied;
- (CGRect)baseline:(UIView *)view;
- (void)apply:(CGRect)rect;
- (void)restore;
@end

@implementation RBFrameTracker
- (CGRect)baseline:(UIView *)v {
    if (_view != v) {
        [self restore];
        _view = v;
        _original = v.frame;
        _applied = CGRectZero;
        _hasApplied = NO;
    } else if (_hasApplied && !CGRectEqualToRect(v.frame, _applied)) {
        _original = v.frame;
    }
    return _original;
}
- (void)apply:(CGRect)rect {
    UIView *v = _view;
    if (!v) return;
    RBPlace(v, rect);
    _applied = v.frame;
    _hasApplied = YES;
}
- (void)restore {
    UIView *v = _view;
    if (v && _hasApplied && CGRectEqualToRect(v.frame, _applied)) {
        RBPlace(v, _original);
    }
    _view = nil;
    _hasApplied = NO;
}
@end

// MARK: - Forward Declarations

@class RBCoordinator;
static RBCoordinator *RBShared(void);

// MARK: - Persistent Bottom Liquid Glass TabBar Controller (All Root Tabs)

@interface RBBottomAdapter : NSObject
@property (nonatomic, weak) UIView<RBBar> *bar;
@property (nonatomic, weak) UIViewController *tabController;
@property (nonatomic, strong) RBGlassContainerView *container;
@property (nonatomic, strong) UIVisualEffectView *groupGlass;
@property (nonatomic, strong) UIVisualEffectView *searchGlass;
@property (nonatomic, strong) UIView *tabLens;
@property (nonatomic, strong) RBPressableButton *magnifier;
@property (nonatomic, strong) NSMapTable<UIView *, NSNumber *> *concealed;
@property (nonatomic, strong) NSHashTable<UIView *> *transparentViews;
@property (nonatomic, strong) NSHashTable<UIControl *> *observedButtons;
@property (nonatomic, strong) NSArray<RBFrameTracker *> *slots;
@property (nonatomic, copy) NSArray<UIControl *> *displayedTabs;
@property (nonatomic, weak) UILabel *followLabel;
@property (nonatomic, copy) NSString *followOriginal;
@property (nonatomic) BOOL mounted;
@property (nonatomic) BOOL showSearch;
@property (nonatomic, copy) void (^onSearchTap)(void);
@property (nonatomic, copy) void (^onTabTap)(void);
- (void)attachToBar:(UIView<RBBar> *)bar tabController:(UIViewController *)tc;
- (void)selectHomeTabIfNeeded;
- (void)layoutWithSearchAvailable:(BOOL)searchAvailable;
- (void)unmount;
@end

@implementation RBBottomAdapter

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _concealed = [NSMapTable weakToStrongObjectsMapTable];
    _transparentViews = [NSHashTable weakObjectsHashTable];
    _observedButtons = [NSHashTable weakObjectsHashTable];
    _slots = @[[RBFrameTracker new], [RBFrameTracker new], [RBFrameTracker new], [RBFrameTracker new]];
    return self;
}

- (void)conceal:(UIView *)v {
    if (!v) return;
    if (![_concealed objectForKey:v] && v.alpha > 0.01) {
        [_concealed setObject:@(v.alpha) forKey:v];
    }
    if (v.alpha != 0) v.alpha = 0;
}

- (void)attachToBar:(UIView<RBBar> *)bar tabController:(UIViewController *)tc {
    if (_bar != bar) {
        [self unmount];
        _bar = bar;
    }
    _tabController = tc;
}

- (void)mountIfNeeded {
    if (_mounted || !_bar) return;
    _mounted = YES;
    _bar.clipsToBounds = NO;

    _container = [[RBGlassContainerView alloc] initWithSpacing:12.0];
    _groupGlass = RBCreateGlassView(NO, NO);
    _tabLens = [UIView new];
    _tabLens.userInteractionEnabled = NO;
    _tabLens.backgroundColor = RBSelectionColor();
    _tabLens.layer.cornerCurve = kCACornerCurveContinuous;
    [_groupGlass.contentView addSubview:_tabLens];

    _searchGlass = RBCreateGlassView(YES, YES);
    _magnifier = [RBPressableButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightMedium];
    [_magnifier setImage:[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:cfg] forState:UIControlStateNormal];
    _magnifier.tintColor = UIColor.labelColor;
    _magnifier.accessibilityLabel = @"搜索";
    _magnifier.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_magnifier addTarget:self action:@selector(searchButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [_searchGlass.contentView addSubview:_magnifier];

    [_container.glassContentView addSubview:_groupGlass];
    [_container.glassContentView addSubview:_searchGlass];
    [_bar insertSubview:_container atIndex:0];
}

- (void)searchButtonTapped {
    if (_onSearchTap) _onSearchTap();
}

- (void)tabButtonTouched {
    if (_onTabTap) _onTabTap();
}

- (void)selectHomeTabIfNeeded {
    if ([_tabController isKindOfClass:UITabBarController.class]) {
        UITabBarController *tc = (UITabBarController *)_tabController;
        if (tc.selectedIndex != 0) tc.selectedIndex = 0;
        return;
    }
    if (_displayedTabs.count > 0) {
        UIControl *homeBtn = _displayedTabs[0];
        if (!homeBtn.selected) RBTriggerControl(homeBtn);
    }
}

- (void)unmount {
    if (!_mounted) return;
    _mounted = NO;
    for (UIControl *btn in _observedButtons.allObjects) {
        [btn removeTarget:self action:@selector(tabButtonTouched) forControlEvents:UIControlEventTouchUpInside];
    }
    [_observedButtons removeAllObjects];

    [_container removeFromSuperview];
    _container = nil;
    _groupGlass = nil;
    _searchGlass = nil;
    _tabLens = nil;
    _magnifier = nil;

    for (UIView *v in _concealed.keyEnumerator.allObjects) {
        NSNumber *a = [_concealed objectForKey:v];
        if (v.alpha == 0 && a) v.alpha = a.doubleValue;
    }
    [_concealed removeAllObjects];
    RBRestoreTransparentViews(_transparentViews);

    for (RBFrameTracker *slot in _slots) [slot restore];
    if ([_followLabel.text isEqualToString:@"关注"] && _followOriginal.length) {
        _followLabel.text = _followOriginal;
    }
    _followLabel = nil;
    _followOriginal = nil;
    _displayedTabs = nil;
}

- (NSArray<UIControl *> *)visibleButtons {
    if (!RBKind(_bar, @"BBPhoneTabBar") || !_bar.window || _bar.hidden || _bar.alpha < 0.05) return nil;
    NSMutableArray<UIControl *> *visible = [NSMutableArray array];
    for (UIView *v in _bar.subviews) {
        if (v == _container) continue;
        if (v.hidden || v.alpha < 0.01 || CGRectIsEmpty(v.bounds)) continue;
        if (RBKind(v, @"BBPhoneTabBarPublishItem") && CGRectIntersectsRect(v.frame, _bar.bounds)) {
            return nil;
        }
        if (RBKind(v, @"BBPhoneTabBarItem") && CGRectIntersectsRect(v.frame, _bar.bounds)) {
            [visible addObject:(UIControl *)v];
        }
    }
    [visible sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(a.center.x) compare:@(b.center.x)];
    }];
    if (!visible.count) {
        NSArray *raw = RBObject(_bar, @"items");
        if ([raw isKindOfClass:NSArray.class]) {
            for (UIView *item in raw) {
                if (RBKind(item, @"BBPhoneTabBarItem") && item.window && !item.hidden &&
                    item.alpha > 0.01 && [item isDescendantOfView:_bar] && !CGRectIsEmpty(item.bounds)) {
                    [visible addObject:(UIControl *)item];
                }
            }
        }
    }
    return visible;
}

- (NSInteger)resolveSelectedIndex:(NSArray<UIControl *> *)buttons {
    for (NSUInteger i = 0; i < buttons.count; i++) {
        if (buttons[i].selected) return (NSInteger)i;
    }
    NSInteger barIdx = RBInteger(_bar, @"selectIndex", -1);
    if (barIdx >= 0 && barIdx < (NSInteger)buttons.count) return barIdx;
    if ([_tabController isKindOfClass:UITabBarController.class]) {
        NSUInteger tcIdx = ((UITabBarController *)_tabController).selectedIndex;
        if (tcIdx < buttons.count) return (NSInteger)tcIdx;
    }
    return 0;
}

- (void)layoutWithSearchAvailable:(BOOL)searchAvailable {
    if (!_bar || !_bar.window) return;
    CGFloat bw = _bar.bounds.size.width;
    CGFloat bh = _bar.bounds.size.height;
    if (bw < 320 || bh < 44 || bh > 150 || bw > _bar.window.bounds.size.height) {
        [self unmount];
        return;
    }
    NSArray<UIControl *> *buttons = [self visibleButtons];
    if (!RBSupportedCount((unsigned)buttons.count)) {
        [self unmount];
        return;
    }

    [self mountIfNeeded];
    _showSearch = searchAvailable;

    RBMakeViewTransparent(_bar, _transparentViews);
    [self conceal:RBObject(_bar, @"bgImgView")];
    [self conceal:RBObject(_bar, @"topLine")];
    for (UIView *sub in _bar.subviews) {
        if (sub == _container || [buttons containsObject:(id)sub]) continue;
        if (RBKind(sub, @"BBPhoneTabBarItem") || RBKind(sub, @"BBPhoneTabBarPublishItem")) continue;
        if ([sub isKindOfClass:UIImageView.class] ||
            (sub.subviews.count == 0 && sub.backgroundColor && ![sub.backgroundColor isEqual:UIColor.clearColor])) {
            [self conceal:sub];
        }
    }

    if (_bar.subviews.firstObject != _container) {
        [_bar sendSubviewToBack:_container];
    }

    RBGeometry g = RBLayout(bw, bh, _bar.window.safeAreaInsets.bottom, (unsigned)buttons.count, searchAvailable);
    if (g.h <= 0) return;

    RBPlace(_container, _bar.bounds);
    RBCapsule(_groupGlass, CGRectMake(g.x, g.y, g.group, g.h));

    CGRect circle = CGRectMake(g.searchX, g.y, g.h, g.h);
    _searchGlass.hidden = !searchAvailable;
    if (searchAvailable) {
        RBCapsule(_searchGlass, circle);
        RBPlace(_magnifier, _searchGlass.contentView.bounds);
    }

    if (![_displayedTabs isEqualToArray:buttons]) {
        for (RBFrameTracker *slot in _slots) [slot restore];
        _displayedTabs = [buttons copy];
    }

    for (NSUInteger i = 0; i < buttons.count; i++) {
        UIControl *btn = buttons[i];
        if (![_observedButtons containsObject:btn]) {
            [btn addTarget:self action:@selector(tabButtonTouched) forControlEvents:UIControlEventTouchUpInside];
            [_observedButtons addObject:btn];
        }
        if (!CGAffineTransformIsIdentity(btn.transform)) continue;
        RBFrameTracker *slot = _slots[i];
        CGRect orig = [slot baseline:btn];
        CGFloat itemH = (orig.size.height >= 36.0 && orig.size.height <= g.h) ? orig.size.height : (g.h - 4.0);
        CGFloat itemY = g.y + (g.h - itemH) * 0.5;
        CGRect targetFrame = CGRectMake(g.x + g.inset + (CGFloat)i * g.slot, itemY, g.slot, itemH);
        if (btn.superview != _bar) {
            targetFrame = [btn.superview convertRect:targetFrame fromView:_bar];
        }
        [slot apply:targetFrame];
    }

    if (buttons.count > 1) {
        UILabel *follow = RBObject(buttons[1], @"titleLabel");
        if ([follow isKindOfClass:UILabel.class] && [follow.text isEqualToString:@"动态"]) {
            if (_followLabel != follow && [_followLabel.text isEqualToString:@"关注"] && _followOriginal.length) {
                _followLabel.text = _followOriginal;
            }
            _followLabel = follow;
            _followOriginal = follow.text;
            follow.text = @"关注";
        }
    }

    NSInteger selectedIdx = [self resolveSelectedIndex:buttons];
    CGRect lensRect = CGRectMake(g.inset + (CGFloat)selectedIdx * g.slot, 5.0, g.slot, g.h - 10.0);
    RBSpringLens(_tabLens, lensRect, YES);
}

@end

// MARK: - Home Top Liquid Glass & Progressive Blur Controller

@interface RBFeedInsets : NSObject {
@public
    RBInsetState content;
    RBInsetState indicator;
    BOOL pendingRelease;
}
@end
@implementation RBFeedInsets
@end

@interface RBHomeAdapter : NSObject
@property (nonatomic, weak) UIViewController *home;
@property (nonatomic, weak) UIScrollView<RBBar> *channels;
@property (nonatomic, weak) UIScrollView *pager;
@property (nonatomic, weak) UIControl *search;
@property (nonatomic, weak) UIView *more;
@property (nonatomic, weak) UIView *background;
@property (nonatomic, weak) UIControl *category;
@property (nonatomic, weak) UIControl *compactSearch;
@property (nonatomic, strong) RBTopBlurBackdrop *topBlur;
@property (nonatomic, strong) RBGlassContainerView *topContainer;
@property (nonatomic, strong) UIVisualEffectView *channelGlass;
@property (nonatomic, strong) UIVisualEffectView *categoryGlass;
@property (nonatomic, strong) UIScrollView *strip;
@property (nonatomic, strong) UIView *lens;
@property (nonatomic, strong) RBPressableButton *categoryButton;
@property (nonatomic, strong) NSMapTable<UIView *, NSNumber *> *concealed;
@property (nonatomic, strong) NSHashTable<UIView *> *transparentViews;
@property (nonatomic, strong) NSHashTable<UIScrollView *> *adjustedFeeds;
@property (nonatomic, strong) RBFrameTracker *pagerFrame, *pagerHostFrame;
@property (nonatomic, copy) NSArray<NSString *> *titles;
@property (nonatomic, copy) NSArray<UIControl *> *sourceItems;
@property (nonatomic, strong) NSMutableArray<RBPressableButton *> *channelButtons;
@property (nonatomic) NSInteger lastSelected;
@property (nonatomic) CGFloat currentTopInset;
@property (nonatomic) BOOL mounted;
@property (nonatomic) BOOL relocated;
@property (nonatomic) BOOL folded;
@property (nonatomic) RBHeader pinnedHeader;
@property (nonatomic) BOOL preferNativeSearch;
@property (nonatomic) BOOL updatingInsets;
@property (nonatomic) BOOL isDraggingPager;
- (void)attachToHome:(UIViewController *)home;
- (BOOL)hasSearchCapability;
- (BOOL)triggerSearchNow;
- (void)handlePagerDidScroll:(UIScrollView *)pager;
- (void)finishPendingReleases;
- (void)layoutNow;
- (void)unmount;
@end

@implementation RBHomeAdapter

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _concealed = [NSMapTable weakToStrongObjectsMapTable];
    _transparentViews = [NSHashTable weakObjectsHashTable];
    _adjustedFeeds = [NSHashTable weakObjectsHashTable];
    _pagerFrame = [RBFrameTracker new];
    _pagerHostFrame = [RBFrameTracker new];
    _channelButtons = [NSMutableArray array];
    _lastSelected = -1;
    return self;
}

- (void)attachToHome:(UIViewController *)home {
    if (_home != home) {
        [self unmount];
        _channels = nil;
        _pager = nil;
        _search = _category = _compactSearch = nil;
        _more = _background = nil;
        _preferNativeSearch = NO;
        _home = home;
    }
}

- (void)conceal:(UIView *)v {
    if (!v) return;
    if (![_concealed objectForKey:v] && v.alpha > 0.01) {
        [_concealed setObject:@(v.alpha) forKey:v];
    }
    if (v.alpha != 0) v.alpha = 0;
}

- (void)handlePagerDidScroll:(UIScrollView *)p {
    if (!_mounted || p != _pager || !_channelButtons.count) return;
    CGFloat pageW = p.bounds.size.width;
    if (pageW < 100.0) return;

    BOOL activeScroll = p.isDragging || p.isDecelerating;
    _isDraggingPager = activeScroll;
    if (!activeScroll) {
        if (_currentTopInset > 0) [self applyFeedTopInset:_currentTopInset];
        return;
    }

    double progress = p.contentOffset.x / pageW;
    if (!isfinite(progress)) return;
    NSInteger count = (NSInteger)_channelButtons.count;
    if (progress < 0.0) progress = 0.0;
    if (progress > (double)(count - 1)) progress = (double)(count - 1);

    NSInteger leftIdx = (NSInteger)floor(progress);
    NSInteger rightIdx = MIN(count - 1, leftIdx + 1);
    double frac = progress - (double)leftIdx;

    CGRect a = _channelButtons[leftIdx].frame;
    CGRect b = _channelButtons[rightIdx].frame;
    double ix = 0.0, iw = 0.0;
    RBInterpolateRange(a.origin.x, a.size.width, b.origin.x, b.size.width, frac, &ix, &iw);
    RBCapsule(_lens, CGRectMake((CGFloat)ix, 4.0, (CGFloat)iw, 32.0));

    NSInteger nearest = (NSInteger)llround(progress);
    for (NSInteger i = 0; i < count; i++) {
        RBPressableButton *btn = _channelButtons[i];
        BOOL active = (i == nearest);
        if (btn.selected != active) {
            btn.selected = active;
            btn.titleLabel.font = [UIFont systemFontOfSize:14 weight:active ? UIFontWeightSemibold : UIFontWeightMedium];
        }
    }
    // Do not walk every feed and change insets on each horizontal scroll frame.
}

- (void)discover {
    UIViewController *home = _home;
    if (!home || !home.isViewLoaded) return;
    if (_channels.window && _pager.window && _search.window && _more.window &&
        [_search isDescendantOfView:home.view] && [_channels isDescendantOfView:home.view] &&
        [_pager isDescendantOfView:home.view]) {
        _category = RBMoreButton(_more, "$__lazy_storage_$_categoryButton");
        _compactSearch = RBMoreButton(_more, "$__lazy_storage_$_searchButton");
        return;
    }

    UIScrollView *tabs = nil;
    UIScrollView *pager = nil;
    for (UIViewController *child in home.childViewControllers) {
        if (!child.isViewLoaded || ![child respondsToSelector:NSSelectorFromString(@"bfc_tabView")]) continue;
        tabs = RBObject(child, @"bfc_tabView");
        pager = RBObject(child, @"bfc_pageView");
        if (RBKind(tabs, @"BFCTabScrollView") && pager) break;
    }
    if (!RBKind(tabs, @"BFCTabScrollView")) {
        tabs = (UIScrollView *)RBFind(home.view, NSClassFromString(@"BFCTabScrollView"), 10);
        pager = nil;
    }
    if (!pager && tabs.superview) {
        pager = (UIScrollView *)RBFind(tabs.superview, NSClassFromString(@"BFCPageScrollView"), 2);
    }
    UIControl *search = (UIControl *)RBFind(home.view, RBClass(RBSearchClass), 12);
    UIView *more = RBFind(home.view, RBClass(RBMoreClass), 12);
    UIView *back = RBFind(home.view, RBClass(RBBackground), 12);

    if (tabs != _channels || pager != _pager || search != _search || more != _more || back != _background) {
        if (_mounted) {
            [self unmount];
        }
        _channels = (UIScrollView<RBBar> *)tabs;
        _pager = pager;
        _search = search;
        _more = more;
        _background = back;
    }
    _category = RBMoreButton(more, "$__lazy_storage_$_categoryButton");
    _compactSearch = RBMoreButton(more, "$__lazy_storage_$_searchButton");
}

- (NSArray<UIControl *> *)topItems {
    if (!RBKind(_channels, @"BFCTabScrollView") || !_channels.window || _channels.hidden ||
        ![_channels respondsToSelector:@selector(items)] ||
        ![_channels respondsToSelector:@selector(selectIndex)]) return nil;
    NSArray *items = _channels.items;
    if (![items isKindOfClass:NSArray.class] || items.count < 2 || items.count > 20) return nil;
    return items;
}

- (NSArray<NSString *> *)readTitles:(NSArray<UIControl *> *)items {
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:items.count];
    NSArray<NSString *> *defaults = @[@"直播", @"推荐", @"热门", @"动画", @"影视"];
    for (UIControl *item in items) {
        if (!RBKind(item, @"BFCTabItem")) return nil;
        UILabel *label = (UILabel *)RBFind(item, UILabel.class, 5);
        NSString *text = label.text.length ? label.text : item.accessibilityLabel;
        if (!text.length && items.count == defaults.count) text = defaults[titles.count];
        if (!text.length) return nil;
        [titles addObject:text];
    }
    return titles;
}

// Remains YES even when user switches to Dynamic/Mall/Mine so the bottom search circle stays persistent.
- (BOOL)hasSearchCapability {
    if (!_home) return NO;
    return (_search != nil) || (_compactSearch != nil);
}

- (BOOL)triggerSearchNow {
    if (!_home || !_home.isViewLoaded || !_home.view.window || _home.presentedViewController) return NO;
    UIControl *primary = (_search.enabled && _search.userInteractionEnabled && !_search.hidden &&
                          _search.window == _home.view.window) ? _search : nil;
    if (_compactSearch.enabled && _compactSearch.userInteractionEnabled && !_compactSearch.hidden &&
        _compactSearch.window == _home.view.window &&
        (_folded || !primary || primary.hidden || (!RBActionEvent(primary) && !primary.gestureRecognizers.count))) {
        primary = _compactSearch;
    }
    if (RBTriggerControl(primary)) return YES;
    if (primary != _compactSearch && _compactSearch.window == _home.view.window &&
        _compactSearch.enabled && _compactSearch.userInteractionEnabled && !_compactSearch.hidden) {
        return RBTriggerControl(_compactSearch);
    }
    return NO;
}

- (void)categoryTapped {
    RBTriggerControl(_category);
}

- (void)channelTapped:(UIButton *)sender {
    NSArray *current = _channels.items;
    if (sender.tag < 0 || (NSUInteger)sender.tag >= current.count || ![current isEqualToArray:_sourceItems]) return;
    UIControl *orig = current[sender.tag];
    if (!orig.enabled) return;
    if (!RBTriggerControl(orig) && [_channels respondsToSelector:@selector(itemClick:)]) {
        [_channels itemClick:orig];
    }
    _isDraggingPager = NO;
    [self layoutNow];
}

- (void)mountIfNeeded {
    if (_mounted || !_home.isViewLoaded) return;
    _mounted = YES;
    _lastSelected = -1;

    _topBlur = [[RBTopBlurBackdrop alloc] initWithFrame:CGRectZero];
    _topContainer = [[RBGlassContainerView alloc] initWithSpacing:10.0];

    _channelGlass = RBCreateGlassView(NO, YES);
    _strip = [UIScrollView new];
    _strip.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _strip.showsHorizontalScrollIndicator = NO;
    _strip.scrollsToTop = NO;
    _strip.backgroundColor = UIColor.clearColor;
    _strip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    _lens = [UIView new];
    _lens.userInteractionEnabled = NO;
    _lens.backgroundColor = RBChannelLensColor();
    _lens.layer.cornerCurve = kCACornerCurveContinuous;
    [_strip addSubview:_lens];
    [_channelGlass.contentView addSubview:_strip];

    _categoryGlass = RBCreateGlassView(YES, YES);
    _categoryButton = [RBPressableButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium];
    [_categoryButton setImage:[UIImage systemImageNamed:@"square.grid.2x2" withConfiguration:cfg] forState:UIControlStateNormal];
    _categoryButton.tintColor = UIColor.labelColor;
    _categoryButton.accessibilityLabel = @"分区";
    _categoryButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_categoryButton addTarget:self action:@selector(categoryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_categoryGlass.contentView addSubview:_categoryButton];

    [_topContainer.glassContentView addSubview:_channelGlass];
    [_topContainer.glassContentView addSubview:_categoryGlass];

    [_home.view addSubview:_topContainer];
}

- (void)clearTopHeaderChromeInHost:(UIView *)host safeTop:(CGFloat)safeTop {
    UIView *seeds[] = { _channels, _search, _more };
    CGFloat limit = safeTop + 115.0;
    for (int i = 0; i < 3; i++) {
        UIView *cur = seeds[i].superview;
        for (int hop = 0; cur && cur != host && hop < 4; ++hop, cur = cur.superview) {
            if ([cur isKindOfClass:UIControl.class] || [cur isKindOfClass:UILabel.class] ||
                [cur isKindOfClass:UIScrollView.class] || [cur isKindOfClass:UIWindow.class]) break;
            RBMakeViewTransparent(cur, _transparentViews);
            for (UIView *sub in cur.subviews) {
                if (sub == _topContainer || sub == _topBlur || sub == _pager || sub == _channels ||
                    sub == _search || sub == _more || [_pager isDescendantOfView:sub]) continue;
                CGRect r = [sub convertRect:sub.bounds toView:host];
                if (CGRectIsEmpty(r) || CGRectGetMaxY(r) > limit || CGRectGetMaxY(r) <= 0) continue;
                BOOL line = r.size.height <= 2.5 && r.size.width > host.bounds.size.width * 0.5;
                BOOL plate = sub.backgroundColor && ![sub.backgroundColor isEqual:UIColor.clearColor];
                BOOL decoration = [sub isKindOfClass:UIVisualEffectView.class] ||
                    (!sub.userInteractionEnabled && (plate || [sub isKindOfClass:UIImageView.class])) || line;
                if (decoration && !RBContainsInteractiveControl(sub, 32)) [self conceal:sub];
            }
        }
    }
}

- (void)placeStatusBarBlurForHost:(UIView *)host width:(CGFloat)width safeTop:(CGFloat)safeTop {
    CGFloat blurHeight = MAX(24.0, safeTop + 8.0);
    UIView *blurHost = (_pager && _pager.superview) ? _pager.superview : host;
    if (_topBlur.superview != blurHost) {
        [_topBlur removeFromSuperview];
        if (blurHost == _pager.superview) {
            [blurHost insertSubview:_topBlur aboveSubview:_pager];
        } else {
            [host insertSubview:_topBlur belowSubview:_topContainer];
        }
    } else if (blurHost == _pager.superview) {
        NSUInteger pagerIdx = [blurHost.subviews indexOfObject:_pager];
        NSUInteger blurIdx = [blurHost.subviews indexOfObject:_topBlur];
        if (pagerIdx != NSNotFound && blurIdx != pagerIdx + 1) {
            [blurHost insertSubview:_topBlur aboveSubview:_pager];
        }
    }
    CGRect frameInHost = CGRectMake(0, 0, width, blurHeight);
    CGRect frameInBlurHost = (blurHost == host) ? frameInHost : [blurHost convertRect:frameInHost fromView:host];
    RBPlace(_topBlur, frameInBlurHost);
}

// The controller may replace either inset while loading, refreshing, or
// reusing a list. Record each one separately and never undo a foreign value.
static BOOL RBFeedBusy(UIScrollView *sv) {
    return sv.isDragging || sv.isTracking || sv.isDecelerating || sv.refreshControl.isRefreshing;
}

static void RBWriteFeedInsets(UIScrollView *sv, CGFloat top, CGFloat indicator) {
    UIEdgeInsets ci = sv.contentInset;
    if (fabs(top - ci.top) > 0.001) {
        CGFloat distance = sv.contentOffset.y + sv.adjustedContentInset.top;
        BOOL atRest = fabs(distance) <= 2.0 && !RBFeedBusy(sv);
        ci.top = top;
        sv.contentInset = ci;
        // Re-read the adjusted inset. UIKit may already have moved the list.
        if (atRest && !RBFeedBusy(sv) && fabs(sv.contentInset.top - top) < 0.001) {
            CGPoint offset = sv.contentOffset;
            CGFloat y = distance - sv.adjustedContentInset.top;
            if (isfinite(y) && fabs(offset.y - y) > 0.001) sv.contentOffset = CGPointMake(offset.x, y);
        }
    }
    UIEdgeInsets si = sv.verticalScrollIndicatorInsets;
    if (fabs(indicator - si.top) > 0.001) {
        si.top = indicator;
        sv.verticalScrollIndicatorInsets = si;
    }
}

// If the host replaced a top inset but left our at-rest offset behind, it
// can look like a perpetual pull. Only settle that exact overscroll.
static void RBSettleReplacedTop(UIScrollView *sv, RBFeedInsets *s) {
    if (!s || !s->content.owned || RBStillOwns(s->content, sv.contentInset.top)) return;
    CGFloat top = sv.adjustedContentInset.top;
    CGFloat system = MAX(0, top - sv.contentInset.top);
    CGPoint offset = sv.contentOffset;
    if (offset.y + top < -2.0 && fabs(offset.y + system + s->content.applied) < 0.001) {
        sv.contentOffset = CGPointMake(offset.x, -top);
    }
}

- (void)restoreFeed:(UIScrollView *)sv {
    RBFeedInsets *s = objc_getAssociatedObject(sv, RBAppliedTopInsetKey);
    if (!s) {
        [_adjustedFeeds removeObject:sv];
        return;
    }
    if (RBFeedBusy(sv)) {
        s->pendingRelease = YES;
        return;
    }
    RBSettleReplacedTop(sv, s);
    CGFloat top = RBReleaseTop(&s->content, sv.contentInset.top);
    CGFloat indicator = RBReleaseTop(&s->indicator, sv.verticalScrollIndicatorInsets.top);
    objc_setAssociatedObject(sv, RBAppliedTopInsetKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [_adjustedFeeds removeObject:sv];
    RBWriteFeedInsets(sv, top, indicator);
}

- (void)finishPendingReleases {
    if (_updatingInsets) return;
    for (UIScrollView *sv in _adjustedFeeds.allObjects) {
        RBFeedInsets *s = objc_getAssociatedObject(sv, RBAppliedTopInsetKey);
        if (s && s->pendingRelease && !RBFeedBusy(sv)) [self restoreFeed:sv];
    }
}

- (void)restoreFeedInsets {
    _currentTopInset = 0;
    for (UIScrollView *sv in _adjustedFeeds.allObjects) [self restoreFeed:sv];
}

- (void)applyFeedTopInset:(CGFloat)desiredInset {
    if (!_pager || desiredInset <= 0 || !isfinite(desiredInset) || _updatingInsets) return;
    _updatingInsets = YES;
    @try {
        NSMutableArray<UIScrollView *> *feeds = [NSMutableArray array];
        RBCollectScrollViews(_pager, 6, feeds);
        CGSize page = _pager.bounds.size;
        BOOL hasFeed = NO;
        NSMutableArray<UIScrollView *> *retired = [_adjustedFeeds.allObjects mutableCopy];
        for (UIScrollView *sv in feeds) {
            if (!RBMainFeedSize(sv.bounds.size.width, sv.bounds.size.height, page.width, page.height,
                                sv.contentSize.width, sv.contentSize.height)) continue;
            if ([sv isKindOfClass:UICollectionView.class]) {
                UICollectionViewLayout *layout = ((UICollectionView *)sv).collectionViewLayout;
                if ([layout isKindOfClass:UICollectionViewFlowLayout.class] &&
                    ((UICollectionViewFlowLayout *)layout).scrollDirection == UICollectionViewScrollDirectionHorizontal)
                    continue;
            }
            RBFeedInsets *s = objc_getAssociatedObject(sv, RBAppliedTopInsetKey);
            if (s) {
                [retired removeObject:sv];
                s->pendingRelease = NO;
            }
            if (!RBFeedBusy(sv)) RBSettleReplacedTop(sv, s);
            if (RBFeedBusy(sv) || sv.contentOffset.y + sv.adjustedContentInset.top < -2.0) {
                if (s) hasFeed = YES;
                continue;
            }
            CGFloat live = sv.contentInset.top, si = sv.verticalScrollIndicatorInsets.top;
            CGFloat system = MAX(0.0, sv.adjustedContentInset.top - live);
            if (!isfinite(live) || !isfinite(si) || !isfinite(system)) continue;
            if (!s) {
                s = [RBFeedInsets new];
                objc_setAssociatedObject(sv, RBAppliedTopInsetKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [_adjustedFeeds addObject:sv];
                RBApplySoftEdgeEffect(sv, NO);
            }
            hasFeed = YES;
            CGFloat minimum = MAX(0.0, desiredInset - system);
            CGFloat top = RBReserveTop(&s->content, live, minimum);
            CGFloat indicator = RBReserveTop(&s->indicator, si, minimum);
            RBWriteFeedInsets(sv, top, indicator);
        }
        for (UIScrollView *sv in retired) [self restoreFeed:sv];
        _currentTopInset = hasFeed ? desiredInset : 0;
    } @finally {
        _updatingInsets = NO;
    }
}

- (void)unmount {
    if (!_mounted) return;
    _mounted = NO;
    _relocated = NO;
    _pinnedHeader = (RBHeader){0};
    _isDraggingPager = NO;
    [_topBlur removeFromSuperview];
    [_topContainer removeFromSuperview];
    _topBlur = nil;
    _topContainer = nil;
    _channelGlass = nil;
    _categoryGlass = nil;
    _strip = nil;
    _lens = nil;
    _categoryButton = nil;
    [_channelButtons removeAllObjects];

    for (UIView *v in _concealed.keyEnumerator.allObjects) {
        NSNumber *a = [_concealed objectForKey:v];
        if (v.alpha == 0 && a) v.alpha = a.doubleValue;
    }
    [_concealed removeAllObjects];
    RBRestoreTransparentViews(_transparentViews);
    [self restoreFeedInsets];
    [_pagerFrame restore];
    [_pagerHostFrame restore];

    _sourceItems = nil;
    _titles = nil;
    _lastSelected = -1;
}

- (void)layoutStrip:(NSArray<UIControl *> *)items selected:(NSInteger)selected {
    CGFloat w = _strip.bounds.size.width;
    BOOL changed = ![_sourceItems isEqualToArray:items];
    if (changed) {
        for (UIButton *b in _channelButtons) [b removeFromSuperview];
        [_channelButtons removeAllObjects];
        _sourceItems = [items copy];
        _lastSelected = -1;
        for (NSUInteger i = 0; i < items.count; i++) {
            RBPressableButton *btn = [RBPressableButton buttonWithType:UIButtonTypeCustom];
            btn.tag = (NSInteger)i;
            [btn setTitle:_titles[i] forState:UIControlStateNormal];
            [btn setTitleColor:RBSecondaryTextColor() forState:UIControlStateNormal];
            [btn setTitleColor:RBAccentTextColor() forState:UIControlStateSelected];
            [btn addTarget:self action:@selector(channelTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_strip addSubview:btn];
            [_channelButtons addObject:btn];
        }
    }

    CGFloat minCell = (items.count == 5 && w >= 196 && w < 236) ? 38.0 : 44.0;
    CGFloat cell = MAX(minCell, (w - 8.0) / (CGFloat)items.count);
    CGFloat x = 4.0;
    CGRect target = CGRectZero;

    for (NSUInteger i = 0; i < _channelButtons.count; i++) {
        RBPressableButton *btn = _channelButtons[i];
        UIControl *orig = items[i];
        BOOL active = ((NSInteger)i == selected);
        btn.enabled = orig.enabled;
        if (!_isDraggingPager) {
            btn.selected = active;
            UIFont *font = [UIFont systemFontOfSize:(minCell < 44.0 ? 13.0 : 14.0)
                                             weight:active ? UIFontWeightSemibold : UIFontWeightMedium];
            if (![btn.titleLabel.font isEqual:font]) btn.titleLabel.font = font;
        }
        btn.accessibilityValue = orig.accessibilityValue;
        CGFloat span = MAX(cell, ceil([btn.titleLabel sizeThatFits:CGSizeMake(300, 40)].width) + 12.0);
        RBPlace(btn, CGRectMake(x, 0, span, 40.0));
        if (active) target = CGRectMake(x, 4.0, span, 32.0);
        x += span;
    }

    CGSize content = CGSizeMake(x + 4.0, 40.0);
    BOOL resized = !CGSizeEqualToSize(content, _strip.contentSize);
    if (resized) _strip.contentSize = content;

    if (!_isDraggingPager && !CGRectIsEmpty(target)) {
        RBSpringLens(_lens, target, _lastSelected >= 0);
        if (selected != _lastSelected || resized) {
            [_strip scrollRectToVisible:CGRectInset(target, -4.0, 0)
                               animated:(_lastSelected >= 0 && !UIAccessibilityIsReduceMotionEnabled())];
            _lastSelected = selected;
        }
    }
}

- (void)layoutNow {
    if (!_home || !_home.isViewLoaded || !_home.view.window) return;
    UIView *host = _home.view;
    CGFloat width = host.bounds.size.width;
    if (width < 320 || width > host.bounds.size.height ||
        UIContentSizeCategoryIsAccessibilityCategory(host.traitCollection.preferredContentSizeCategory)) {
        [self unmount];
        return;
    }

    [self discover];
    NSArray<UIControl *> *items = [self topItems];
    if (!items.count) {
        [self unmount];
        return;
    }
    NSInteger selected = _channels.selectIndex;
    if (selected < 0 || selected >= (NSInteger)items.count) {
        [self unmount];
        return;
    }
    NSArray<NSString *> *titles = [self readTitles:items];
    if (titles.count != items.count) {
        [self unmount];
        return;
    }

    CGRect origTabs = [_channels convertRect:_channels.bounds toView:host];
    if (origTabs.size.height < 16 || origTabs.size.height > 90 || origTabs.origin.y > 180 || origTabs.size.width < 105) {
        [self unmount];
        return;
    }

    BOOL hasSearch = [_search isKindOfClass:UIControl.class] && _search.window && !_search.hidden &&
                     _search.enabled && _search.userInteractionEnabled;
    BOOL compact = _compactSearch.window && !_compactSearch.hidden && RBActionEvent(_compactSearch);
    BOOL canOpen = hasSearch && (RBActionEvent(_search) || _search.gestureRecognizers.count > 0 || compact);
    BOOL hasCategory = _category && !_category.hidden && _category.alpha > 0.01 && RBActionEvent(_category);

    CGFloat safeTop = host.safeAreaInsets.top;
    CGRect searchRect = hasSearch ? [_search convertRect:_search.bounds toView:host] : CGRectZero;
    BOOL expanded = hasSearch && CGRectGetMidY(searchRect) >= safeTop + 8.0 && searchRect.size.width > 80.0 &&
                    CGRectGetMidY(searchRect) < CGRectGetMidY(origTabs) - 10.0;
    RBHeader pin = _pinnedHeader;
    if (!RBHeaderFits(pin, width, safeTop) || (expanded && hasCategory && !pin.category)) {
        pin = expanded ? RBExpandedHeader(width, safeTop, CGRectGetMinX(searchRect),
                                          CGRectGetMaxX(searchRect), CGRectGetMidY(searchRect), hasCategory)
                       : (RBHeader){0};
    }
    BOOL move = !_preferNativeSearch && RBHeaderFits(pin, width, safeTop) &&
                (canOpen || (_relocated && compact));
    // A genuine failure of native controls must release the hidden originals,
    // frame and insets together. Never leave a partially relocated home.
    if (_mounted && _relocated != move) [self unmount];
    CGFloat barH = 40.0;
    CGFloat catGap = pin.category ? 10.0 : 0.0;
    CGFloat catW = pin.category ? barH : 0.0;
    CGFloat left = pin.left, right = pin.right, y = pin.y;
    CGFloat stripW = right - left - catW - catGap;
    hasCategory = hasCategory && pin.category;
    if (!move) {
        hasCategory = NO;
        catW = 0; catGap = 0;
        left = MAX(12.0, CGRectGetMinX(origTabs));
        right = MIN(width - 12.0, CGRectGetMaxX(origTabs));
        if (_more.window && !_more.hidden) {
            CGFloat edge = CGRectGetMinX([_more convertRect:_more.bounds toView:host]);
            if (edge > width * 0.5) right = MIN(right, edge - 6.0);
        }
        stripW = right - left;
        y = MAX(MAX(24.0, safeTop + 8.0), CGRectGetMidY(origTabs) - barH * 0.5);
        if (stripW < 105.0) {
            [self unmount];
            return;
        }
    }

    [self mountIfNeeded];
    _folded = !expanded;
    _relocated = move;
    if (move) _pinnedHeader = pin;
    _isDraggingPager = _pager.isDragging || _pager.isDecelerating;
    if (![titles isEqualToArray:_titles]) {
        _titles = titles;
        _sourceItems = nil;
    }

    if (move) {
        [self conceal:_search];
        [self conceal:_more];
    }
    [self conceal:_channels];
    if (_background && !RBContainsInteractiveControl(_background, 32)) {
        CGRect back = [_background convertRect:_background.bounds toView:host];
        if (CGRectGetMaxY(back) <= safeTop + 115.0 && CGRectGetMaxY(back) > 0) [self conceal:_background];
    }
    [self clearTopHeaderChromeInHost:host safeTop:safeTop];

    CGFloat barBottom = y + barH;
    RBPlace(_topContainer, CGRectMake(left, y, right - left, barH));

    RBCapsule(_channelGlass, CGRectMake(0, 0, stripW, barH));
    RBPlace(_strip, _channelGlass.contentView.bounds);

    _categoryGlass.hidden = !hasCategory;
    if (hasCategory) {
        CGRect catRect = CGRectMake(stripW + catGap, 0, catW, barH);
        RBCapsule(_categoryGlass, catRect);
        RBPlace(_categoryButton, _categoryGlass.contentView.bounds);
    }

    [self layoutStrip:items selected:selected];

    if (move && [_pager isKindOfClass:UIScrollView.class] && _pager.window &&
        CGAffineTransformIsIdentity(_pager.transform)) {
        UIView *pagerHost = _pager.superview;
        if (pagerHost && pagerHost != host && CGAffineTransformIsIdentity(pagerHost.transform)) {
            CGRect origHost = [_pagerHostFrame baseline:pagerHost];
            if (origHost.origin.y > 0.5) {
                CGFloat top = [host convertPoint:CGPointZero toView:pagerHost.superview].y;
                CGFloat grow = origHost.origin.y - top;
                if (grow > 0.5) {
                    [_pagerHostFrame apply:CGRectMake(origHost.origin.x, top, origHost.size.width,
                                                      origHost.size.height + grow)];
                }
            }
        } else {
            [_pagerHostFrame restore];
        }
        CGRect origPage = [_pagerFrame baseline:_pager];
        CGFloat barBottomInPager = [host convertPoint:CGPointMake(0, barBottom) toView:_pager.superview].y;
        RBPagerLayout pl = RBPagerFullBleed(origPage.origin.y, origPage.size.height, barBottomInPager);
        [self applyFeedTopInset:pl.extraTopInset];
        if (_currentTopInset <= 0 && pl.extraTopInset > 0) {
            // Loading and non-feed pages have no list to inset yet. Leave
            // their visible content below the controls until a feed appears.
            CGFloat edge = MIN(pl.extraTopInset, MAX(0.0, pl.pageHeight - 1.0));
            pl.pageTop = edge;
            pl.pageHeight -= edge;
        }
        [_pagerFrame apply:CGRectMake(origPage.origin.x, pl.pageTop, origPage.size.width, pl.pageHeight)];
    }
    [self placeStatusBarBlurForHost:host width:width safeTop:safeTop];
    [host bringSubviewToFront:_topContainer];
}

@end

// MARK: - Central Event-Driven Coordinator & Full-App Consistency

@interface RBCoordinator : NSObject
@property (nonatomic, strong) RBHomeAdapter *homeAdapter;
@property (nonatomic, strong) RBBottomAdapter *bottomAdapter;
@property (nonatomic, strong) NSTimer *watchdog;
@property (nonatomic) BOOL swizzledHome;
@property (nonatomic) BOOL swizzledTabBar;
@property (nonatomic) BOOL swizzledPager;
@property (nonatomic) BOOL isSyncing;
@property (nonatomic) BOOL layoutScheduled;
@property (nonatomic, strong) RBPageAppearance *appearance;
@property (nonatomic, weak) UIWindow *searchWindow;
@property (nonatomic, weak) UIViewController *searchController;
@property (nonatomic, strong) NSTimer *searchTimer;
@property (nonatomic) CFTimeInterval searchDeadline, searchCooldown;
@property (nonatomic) BOOL dispatchingSearch, selectingHome;
- (void)cancelSearch;
- (void)advanceSearch;
- (void)start;
- (void)scheduleLayout;
- (void)syncInline;
- (void)syncNow;
@end

static UIWindow *RBKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow && w.rootViewController) return w;
        }
    }
    return nil;
}

static BOOL RBIsHomeVC(UIViewController *vc) {
    if (!vc) return NO;
    return RBKind(vc, RBHomeClass) ||
           ([vc respondsToSelector:NSSelectorFromString(@"makeFoldWithAnimated:")] &&
            [vc respondsToSelector:NSSelectorFromString(@"bfc_tabHeightInTabController:")] &&
            [vc respondsToSelector:NSSelectorFromString(@"isHomeViewStatusDidAppear")]);
}

static UIViewController *RBTopVisibleVC(UIViewController *vc, int depth) {
    if (!vc || depth <= 0) return nil;
    if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
        return RBTopVisibleVC(vc.presentedViewController, depth - 1);
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        UIViewController *vis = ((UINavigationController *)vc).visibleViewController;
        return vis ? RBTopVisibleVC(vis, depth - 1) : vc;
    }
    if ([vc isKindOfClass:UITabBarController.class]) {
        UIViewController *sel = ((UITabBarController *)vc).selectedViewController;
        return sel ? RBTopVisibleVC(sel, depth - 1) : vc;
    }
    return vc;
}

static UIViewController *RBFindVisibleHome(UIViewController *vc, int depth) {
    if (!vc || depth <= 0 || !vc.viewIfLoaded.window || vc.view.hidden || vc.view.alpha < 0.01) return nil;
    if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) return nil;
    if ([vc isKindOfClass:UINavigationController.class]) {
        return RBFindVisibleHome(((UINavigationController *)vc).visibleViewController, depth - 1);
    }
    if ([vc isKindOfClass:UITabBarController.class]) {
        UIViewController *sel = ((UITabBarController *)vc).selectedViewController;
        if (sel) return RBFindVisibleHome(sel, depth - 1);
    }
    if (RBIsHomeVC(vc)) return vc;
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *found = RBFindVisibleHome(child, depth - 1);
        if (found) return found;
    }
    return nil;
}

static UIViewController *RBFindTabController(UIViewController *vc, int depth) {
    if (!vc || depth <= 0) return nil;
    if (RBKind(vc, @"BBPhoneTabBarControllerV2") || [vc isKindOfClass:UITabBarController.class]) return vc;
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *found = RBFindTabController(child, depth - 1);
        if (found) return found;
    }
    return nil;
}

// Subclass-scoped swizzle trampolines (re-entrancy guarded).
static void (*RBOrigTabBarLayout)(id, SEL) = NULL;
static void RBHookTabBarLayout(id self, SEL _cmd) {
    if (RBOrigTabBarLayout) RBOrigTabBarLayout(self, _cmd);
    [RBShared() syncInline];
}

static void (*RBOrigHomeLayout)(id, SEL) = NULL;
static void RBHookHomeLayout(id self, SEL _cmd) {
    if (RBOrigHomeLayout) RBOrigHomeLayout(self, _cmd);
    [RBShared() syncInline];
}

static void (*RBOrigHomeAppear)(id, SEL, BOOL) = NULL;
static void RBHookHomeAppear(id self, SEL _cmd, BOOL animated) {
    if (RBOrigHomeAppear) RBOrigHomeAppear(self, _cmd, animated);
    [RBShared() scheduleLayout];
}

static void (*RBOrigHomeDisappear)(id, SEL, BOOL) = NULL;
static void RBHookHomeDisappear(id self, SEL _cmd, BOOL animated) {
    if (RBOrigHomeDisappear) RBOrigHomeDisappear(self, _cmd, animated);
    [RBShared() scheduleLayout];
}

static void (*RBOrigPagerSetOffset)(id, SEL, CGPoint) = NULL;
static void RBHookPagerSetOffset(id self, SEL _cmd, CGPoint offset) {
    if (RBOrigPagerSetOffset) RBOrigPagerSetOffset(self, _cmd, offset);
    RBCoordinator *c = RBShared();
    if (!c.isSyncing && [self isKindOfClass:UIScrollView.class]) {
        [c.homeAdapter handlePagerDidScroll:(UIScrollView *)self];
    }
}

@implementation RBCoordinator

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _homeAdapter = [RBHomeAdapter new];
    _bottomAdapter = [RBBottomAdapter new];
    _appearance = [RBPageAppearance new];
    __weak RBCoordinator *weakSelf = self;
    _bottomAdapter.onSearchTap = ^{
        [weakSelf handleCrossTabSearch];
    };
    _bottomAdapter.onTabTap = ^{
        if (!weakSelf.selectingHome) [weakSelf cancelSearch];
        [weakSelf scheduleLayout];
    };
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(appDidBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(appWillResignActive) name:UIApplicationWillResignActiveNotification object:nil];
    return self;
}

// One cancellable request, tied to the initiating tab controller and window.
// Both appearance/layout callbacks and a bounded timer can make progress.
- (void)cancelSearch {
    [_searchTimer invalidate];
    _searchTimer = nil;
    _searchWindow = nil;
    _searchController = nil;
    _searchDeadline = 0;
}

- (void)advanceSearch {
    if (!_searchTimer || _dispatchingSearch || _selectingHome) return;
    UIViewController *tc = _searchController;
    UIWindow *window = _searchWindow;
    if (!window || !tc || tc != _bottomAdapter.tabController || !window.isKeyWindow ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        tc.presentedViewController || tc.isBeingDismissed) {
        [self cancelSearch];
        return;
    }
    UIViewController *home = RBFindVisibleHome(window.rootViewController, 20);
    if (CACurrentMediaTime() >= _searchDeadline) {
        [self cancelSearch];
        if (home && home == _homeAdapter.home && home.viewIfLoaded.window == window &&
            !home.transitionCoordinator && !tc.transitionCoordinator) {
            // Never strand the user with an invisible original search control.
            _homeAdapter.preferNativeSearch = YES;
            [self scheduleLayout];
        }
        return;
    }
    if (!home || home.viewIfLoaded.window != window || home.isBeingDismissed ||
        home.transitionCoordinator || tc.transitionCoordinator) return;
    if ([tc isKindOfClass:UITabBarController.class] && ((UITabBarController *)tc).selectedIndex != 0) return;
    _dispatchingSearch = YES;
    @try {
        [_homeAdapter attachToHome:home];
        [_homeAdapter discover];
        if ([_homeAdapter triggerSearchNow]) {
            _homeAdapter.preferNativeSearch = NO;
            _searchCooldown = CACurrentMediaTime() + 0.65;
            [self cancelSearch];
        }
    } @finally {
        _dispatchingSearch = NO;
    }
}

- (void)handleCrossTabSearch {
    if (_searchTimer || _dispatchingSearch || CACurrentMediaTime() < _searchCooldown) return;
    UIWindow *window = _bottomAdapter.bar.window;
    UIViewController *tc = _bottomAdapter.tabController;
    if (!window || !window.isKeyWindow || !tc || tc.presentedViewController) return;
    _searchWindow = window;
    _searchController = tc;
    _searchDeadline = CACurrentMediaTime() + 3.0;
    __weak RBCoordinator *weakSelf = self;
    _searchTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf advanceSearch];
    }];
    [NSRunLoop.mainRunLoop addTimer:_searchTimer forMode:NSRunLoopCommonModes];
    if (!RBFindVisibleHome(window.rootViewController, 20)) {
        _selectingHome = YES;
        @try {
            [_bottomAdapter selectHomeTabIfNeeded];
        } @finally {
            _selectingHome = NO;
        }
    }
    [self advanceSearch];
}

- (void)adaptActiveSecondaryPage:(UIViewController *)topVC {
    if (!topVC || !topVC.isViewLoaded || !topVC.view.window ||
        RBIsHomeVC(topVC) || RBIsMediaOrExcludedVC(topVC) ||
        topVC.view.bounds.size.width > topVC.view.bounds.size.height) {
        [_appearance restore];
        return;
    }
    UINavigationController *nav = topVC.navigationController;
    if (nav && !nav.navigationBarHidden && nav.visibleViewController == topVC) {
        [_appearance updateBar:nav.navigationBar item:topVC.navigationItem];
    } else {
        [_appearance restore];
    }
    NSMutableArray<UIScrollView *> *scrolls = [NSMutableArray array];
    RBCollectScrollViews(topVC.view, 5, scrolls);
    for (UIScrollView *sv in scrolls) {
        if (sv.bounds.size.height >= 220.0) {
            RBApplySoftEdgeEffect(sv, YES);
        }
    }
}

- (void)installHooksIfNeededForHome:(UIViewController *)home tabBar:(UIView *)tabBar pager:(UIScrollView *)pager {
    if (!_swizzledTabBar && RBKind(tabBar, @"BBPhoneTabBar")) {
        IMP orig = NULL;
        if (RBHookMethodSafe(tabBar.class, @selector(layoutSubviews), (IMP)RBHookTabBarLayout, &orig)) {
            RBOrigTabBarLayout = (void (*)(id, SEL))orig;
            _swizzledTabBar = YES;
        }
    }
    if (!_swizzledHome && home) {
        IMP origL = NULL, origA = NULL, origD = NULL;
        if (RBHookMethodSafe(home.class, @selector(viewDidLayoutSubviews), (IMP)RBHookHomeLayout, &origL)) {
            RBOrigHomeLayout = (void (*)(id, SEL))origL;
        }
        if (RBHookMethodSafe(home.class, @selector(viewDidAppear:), (IMP)RBHookHomeAppear, &origA)) {
            RBOrigHomeAppear = (void (*)(id, SEL, BOOL))origA;
        }
        if (RBHookMethodSafe(home.class, @selector(viewWillDisappear:), (IMP)RBHookHomeDisappear, &origD)) {
            RBOrigHomeDisappear = (void (*)(id, SEL, BOOL))origD;
        }
        _swizzledHome = YES;
    }
    if (!_swizzledPager && RBKind(pager, @"BFCPageScrollView")) {
        IMP origP = NULL;
        if (RBHookMethodSafe(pager.class, @selector(setContentOffset:), (IMP)RBHookPagerSetOffset, &origP)) {
            RBOrigPagerSetOffset = (void (*)(id, SEL, CGPoint))origP;
            _swizzledPager = YES;
        }
    }
}

- (void)syncInline {
    if (_isSyncing) return;
    [self syncNow];
}

- (void)scheduleLayout {
    if (_isSyncing || _layoutScheduled) return;
    _layoutScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_layoutScheduled = NO;
        [self syncNow];
    });
}

- (void)syncNow {
    if (_isSyncing) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    UIWindow *window = RBKeyWindow();
    if (!window) {
        [_appearance restore];
        [self cancelSearch];
        return;
    }

    _isSyncing = YES;
    @try {
        [_homeAdapter finishPendingReleases];
        UIViewController *tc = RBFindTabController(window.rootViewController, 8);
        UIView *bar = RBObject(tc, @"customTabBar");
        if (!bar) bar = RBFind(window, NSClassFromString(@"BBPhoneTabBar"), 14);

        UIViewController *home = RBFindVisibleHome(window.rootViewController, 20);
        if (home) {
            [_appearance restore];
            [_homeAdapter attachToHome:home];
            [_homeAdapter layoutNow];
        } else {
            if (_homeAdapter.mounted && !_homeAdapter.home.viewIfLoaded.window) {
                [_homeAdapter unmount];
            }
            UIViewController *topVC = RBTopVisibleVC(window.rootViewController, 12);
            [self adaptActiveSecondaryPage:topVC];
        }

        [self installHooksIfNeededForHome:home tabBar:bar pager:_homeAdapter.pager];

        if (bar && RBKind(bar, @"BBPhoneTabBar")) {
            [_bottomAdapter attachToBar:(UIView<RBBar> *)bar tabController:tc];
            // The home controller may not exist on a cold launch into another tab.
            BOOL canSelectHome = [tc isKindOfClass:UITabBarController.class] &&
                                 ((UITabBarController *)tc).viewControllers.count > 0;
            BOOL searchReady = tc && ([_homeAdapter hasSearchCapability] || canSelectHome);
            [_bottomAdapter layoutWithSearchAvailable:searchReady];
        } else if (_bottomAdapter.mounted) {
            [_bottomAdapter unmount];
        }
    } @finally {
        _isSyncing = NO;
    }
    if (_searchTimer) [self advanceSearch];
}

- (void)startWatchdog {
    if (_watchdog.valid) return;
    __weak RBCoordinator *weakSelf = self;
    _watchdog = [NSTimer timerWithTimeInterval:1.5 repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf syncNow];
    }];
    _watchdog.tolerance = 0.3;
    [NSRunLoop.mainRunLoop addTimer:_watchdog forMode:NSRunLoopCommonModes];
}

- (void)appDidBecomeActive {
    [self startWatchdog];
    [self scheduleLayout];
}

- (void)appWillResignActive {
    [self cancelSearch];
    [_watchdog invalidate];
    _watchdog = nil;
}

- (void)start {
    [self startWatchdog];
    [self syncNow];
}

@end

static RBCoordinator *RBShared(void) {
    static RBCoordinator *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [RBCoordinator new];
    });
    return instance;
}

__attribute__((constructor)) static void RBInstall(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 15) return;
        [RBShared() start];
    });
}
