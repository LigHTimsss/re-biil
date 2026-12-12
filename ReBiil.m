// ReBiil 9.4.0 (90400100). No app headers required.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Geometry.h"

static NSString *const RBHomeClass = @"_TtC10BBListHome18HomeViewController";
static NSString *const RBSearchClass = @"_TtC10BBListHome13SearchControl";
static NSString *const RBMoreClass = @"_TtC10BBListHome14MoreActionView";
static NSString *const RBBackground = @"_TtC10BBListHome20TabBarBackgroundView";

@protocol RBBar <NSObject>
- (NSArray *)items;
- (NSInteger)selectIndex;
- (UIView *)topLine;
- (UIImageView *)bgImgView;
- (void)itemClick:(UIControl *)item;
@end

static BOOL RBKind(id obj, NSString *name) {
    Class c = NSClassFromString(name);
    return c && [obj isKindOfClass:c];
}

// Only access version-matched object-returning getters. Never use KVC on the feed.
static id RBObject(id host, NSString *key) {
    SEL sel = NSSelectorFromString(key);
    if (![host respondsToSelector:sel]) return nil;
    Method m = class_getInstanceMethod([host class], sel);
    if (!m || method_getTypeEncoding(m)[0] != '@' || method_getNumberOfArguments(m) != 2) return nil;
    return ((id (*)(id,SEL))objc_msgSend)(host, sel);
}

static UIView *RBFind(UIView *root, Class target, int depth) {
    if (!root || !target || depth < 0) return nil;
    if ([root isKindOfClass:target]) return root;
    if ([root isKindOfClass:UICollectionView.class] || [root isKindOfClass:UITableView.class]) return nil;
    for (UIView *v in root.subviews) {
        UIView *result = RBFind(v,target,depth-1);
        if (result) return result;
    }
    return nil;
}

static UIControl *RBMoreButton(UIView *more, const char *name) {
    if (!RBKind(more,RBMoreClass)) return nil;
    Ivar field = class_getInstanceVariable(more.class, name);
    // The two fields are lazy optional UIButton references in 90400100.
    id button = field ? object_getIvar(more,field) : nil;
    return [button isKindOfClass:UIControl.class] && [button isDescendantOfView:more] ? button : nil;
}

static UIControlEvents RBAction(UIControl *button) {
    if (!button.enabled || !button.userInteractionEnabled) return 0;
    UIControlEvents events = button.allControlEvents;
    if (events & UIControlEventTouchUpInside) return UIControlEventTouchUpInside;
    if (events & UIControlEventPrimaryActionTriggered) return UIControlEventPrimaryActionTriggered;
    return 0;
}

static UIColor *RBAccent(void) {
    return [UIColor colorWithRed:0xfb/255.0 green:0x72/255.0 blue:0x99/255.0 alpha:1];
}

static UIVisualEffectView *RBGlass(void) {
    UIVisualEffect *effect = nil;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion>=26) {
        Class glass = NSClassFromString(@"UIGlassEffect");
        SEL regular = NSSelectorFromString(@"effectWithStyle:");
        if (!UIAccessibilityIsReduceTransparencyEnabled() && [glass isSubclassOfClass:UIVisualEffect.class]) {
            if ([glass respondsToSelector:regular])
                effect = ((id (*)(id,SEL,NSInteger))objc_msgSend)(glass,regular,0);

        }
    }
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:
        effect ?: [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial]];
    v.userInteractionEnabled = NO;
    v.accessibilityElementsHidden = YES;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    if (!effect) {
        v.layer.borderColor = [UIColor colorWithWhite:0.7 alpha:0.32].CGColor;
        v.layer.borderWidth = 0.6;
        v.clipsToBounds = YES;
    }
    return v;
}

static void RBPlace(UIView *v, CGRect r) {
    if (!CGRectEqualToRect(v.frame,r)) v.frame = r;
}

static void RBCapsule(UIView *v, CGRect r) {
    RBPlace(v,r);
    v.layer.cornerRadius = r.size.height/2;
}

static void RBHighlight(UIView *lens, CGRect target) {
    if (CGRectEqualToRect(lens.frame,target)) return;
    BOOL animate = !CGRectIsEmpty(lens.frame) && !UIAccessibilityIsReduceMotionEnabled();
    [UIView animateWithDuration:animate ? 0.25 : 0 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
        animations:^{ RBCapsule(lens,target); } completion:nil];
}

// Track only what was actually changed. Fresh host layout wins over a saved frame.
@interface RBFrame : NSObject
@property(nonatomic,weak) UIView *view;
@property(nonatomic) CGRect original, applied;
@property(nonatomic) CGPoint origin, appliedOrigin;
- (CGRect)baseline:(UIView *)view;
- (void)apply:(CGRect)rect centered:(BOOL)centered;
- (void)restore;
@end
@implementation RBFrame
- (CGRect)baseline:(UIView *)v {
    if (_view != v) { [self restore]; _view=v; _original=v.frame; _origin=v.bounds.origin; }
    if (!CGRectEqualToRect(v.frame,_applied)) _original=v.frame;
    if (!CGPointEqualToPoint(v.bounds.origin,_appliedOrigin)) _origin=v.bounds.origin;
    return _original;
}
- (void)apply:(CGRect)rect centered:(BOOL)centered {
    UIView *v = _view;
    RBPlace(v,rect);
    _applied=v.frame;
    if (centered) {
        CGRect bounds = v.bounds;
        bounds.origin = CGPointMake(_origin.x+(_original.size.width-rect.size.width)/2,
                                    _origin.y+(_original.size.height-rect.size.height)/2);
        if (!CGRectEqualToRect(bounds,v.bounds)) v.bounds=bounds;
        _appliedOrigin=v.bounds.origin;
    }
}
- (void)restore {
    UIView *v=_view;
    if (!v) return;
    if (CGRectEqualToRect(v.frame,_applied)) RBPlace(v,_original);
    if (CGPointEqualToPoint(v.bounds.origin,_appliedOrigin) && !CGPointEqualToPoint(_origin,_appliedOrigin)) {
        CGRect bounds=v.bounds; bounds.origin=_origin; v.bounds=bounds;
    }
    _view=nil;
}
@end

@interface RBSession : NSObject
@property(nonatomic,weak) UIViewController *home;
@property(nonatomic,weak) UIView<RBBar> *bottom;
@property(nonatomic,weak) UIScrollView<RBBar> *channels;
@property(nonatomic,weak) UIScrollView *pager;
@property(nonatomic,weak) UIControl *search;
@property(nonatomic,weak) UIView *more,*background;
@property(nonatomic,weak) UIControl *category, *compactSearch;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) NSMapTable<UIView *,NSNumber *> *hidden;
@property(nonatomic,strong) NSArray<RBFrame *> *slots;
@property(nonatomic,strong) RBFrame *pageFrame;
@property(nonatomic,strong) UIView *row, *lens, *tabLens;
@property(nonatomic,strong) UIVisualEffectView *plate,*group,*circle;
@property(nonatomic,strong) UIButton *magnifier,*categoryIcon;
@property(nonatomic,strong) UIScrollView *strip;
@property(nonatomic,copy) NSArray<NSString *> *titles;
@property(nonatomic,copy) NSArray<UIControl *> *sourceItems;
@property(nonatomic) NSInteger previous;
@property(nonatomic) BOOL mounted, folded;
@property(nonatomic,weak) UILabel *followLabel;
@property(nonatomic,copy) NSString *followOriginal;
@property(nonatomic) NSUInteger ticks;
@end

@implementation RBSession
- (void)conceal:(UIView *)v {
    if (!v) return;
    if (![_hidden objectForKey:v] || v.alpha>0) [_hidden setObject:@(v.alpha) forKey:v];
    if (v.alpha!=0) v.alpha=0;
}
- (void)unmount {
    if (!_mounted) return;
    _mounted=NO;
    [_row removeFromSuperview]; [_group removeFromSuperview];
    [_circle removeFromSuperview]; [_magnifier removeFromSuperview];
    for (UIView *v in _hidden.keyEnumerator)
        if (v.alpha==0) v.alpha=[_hidden objectForKey:v].doubleValue;
    [_hidden removeAllObjects];
    for (RBFrame *slot in _slots) [slot restore];
    [_pageFrame restore];
    if ([_followLabel.text isEqualToString:@"关注"]) _followLabel.text=_followOriginal;
    _followLabel=nil; _followOriginal=nil;
    _sourceItems=nil; _titles=nil;
}
- (void)stop { [_timer invalidate]; _timer=nil; [self unmount]; }

- (UIButton *)icon:(NSString *)name label:(NSString *)label action:(SEL)action size:(CGFloat)size {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:name withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightMedium]]
        forState:UIControlStateNormal];
    b.tintColor=UIColor.labelColor;
    b.accessibilityLabel=label;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)mount {
    _mounted=YES;
    _previous=-1;
    _hidden=[NSMapTable weakToStrongObjectsMapTable];
    _pageFrame=[RBFrame new];
    _slots=@[[RBFrame new],[RBFrame new],[RBFrame new],[RBFrame new]];
    _row=[UIView new];
    _plate=RBGlass();
    _strip=[UIScrollView new];
    _strip.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
    _strip.showsHorizontalScrollIndicator=NO;
    _strip.scrollsToTop=NO;
    _lens=[UIView new];
    _lens.userInteractionEnabled=NO;
    _lens.backgroundColor=[RBAccent() colorWithAlphaComponent:0.22];
    [_strip addSubview:_lens];
    [_row addSubview:_plate];
    [_row addSubview:_strip];
    _categoryIcon=[self icon:@"square.grid.2x2" label:@"分区" action:@selector(categoryTapped) size:17];
    [_row addSubview:_categoryIcon];
    [_home.view addSubview:_row];

    _group=RBGlass();
    _tabLens=[UIView new];
    _tabLens.backgroundColor=[UIColor.labelColor colorWithAlphaComponent:0.08];
    [_group.contentView addSubview:_tabLens];
    [_bottom insertSubview:_group atIndex:0];
    _circle=RBGlass();
    _magnifier=[self icon:@"magnifyingglass" label:@"搜索" action:@selector(searchTapped) size:23];
    [_bottom addSubview:_circle]; [_bottom addSubview:_magnifier];
}

- (void)searchTapped {
    if (!_mounted || !_home.view.window || _home.presentedViewController) return;
    UIControl *button=_search;
    if (_compactSearch && !_compactSearch.hidden && _compactSearch.alpha>0 &&
        RBAction(_compactSearch) && (_folded || _search.hidden || !RBAction(button))) button=_compactSearch;
    UIControlEvents event=RBAction(button);
    if (event && button.window && !button.hidden) [button sendActionsForControlEvents:event];
    else [self unmount];
}
- (void)categoryTapped {
    UIControlEvents event=RBAction(_category);
    if (event) [_category sendActionsForControlEvents:event];
}
- (void)selectChannel:(UIButton *)sender {
    NSArray *current=_channels.items;
    if (sender.tag<0 || (NSUInteger)sender.tag>=current.count ||
        ![current isEqualToArray:_sourceItems]) return;
    UIControl *button=current[sender.tag];
    if (!button.enabled) return;
    UIControlEvents event=RBAction(button);
    if (event) [button sendActionsForControlEvents:event];
    else if ([_channels respondsToSelector:@selector(itemClick:)]) [_channels itemClick:button];
    [self refresh];
}

- (void)discover {
    UIViewController *home=_home;
    UIViewController *root=home.tabBarController;
    for (UIViewController *v=home; v; v=v.parentViewController)
        if (RBKind(v,@"BBPhoneTabBarControllerV2")) {root=v;break;}
    UIView *bar=RBObject(root,@"customTabBar");
    if (!bar) bar=RBFind(home.view.window,NSClassFromString(@"BBPhoneTabBar"),7);
    UIScrollView *tabs=nil,*pager=nil;
    for (UIViewController *child in home.childViewControllers) {
        if (!child.isViewLoaded || ![child respondsToSelector:NSSelectorFromString(@"bfc_tabView")]) continue;
        tabs=RBObject(child,@"bfc_tabView");
        pager=RBObject(child,@"bfc_pageView");
        if (RBKind(tabs,@"BFCTabScrollView") && pager) break;
    }
    if (!tabs) tabs=(id)RBFind(home.view,NSClassFromString(@"BFCTabScrollView"),5);
    if (!pager) pager=(id)RBFind(tabs.superview,NSClassFromString(@"BFCPageScrollView"),2);
    UIControl *search=(id)RBFind(home.view,NSClassFromString(RBSearchClass),7);
    UIView *more=RBFind(home.view,NSClassFromString(RBMoreClass),6);
    UIView *back=RBFind(home.view,NSClassFromString(RBBackground),6);
    if (tabs!=_channels || pager!=_pager || bar!=_bottom || _search!=search || more!=_more || back!=_background)
        [self unmount];
    _channels=(id)tabs; _pager=pager; _bottom=(id)bar; _search=search; _more=more; _background=back;
    _category=RBMoreButton(more,"$__lazy_storage_$_categoryButton");
    _compactSearch=RBMoreButton(more,"$__lazy_storage_$_searchButton");
}

- (BOOL)ready {
    if (!RBKind(_channels,@"BFCTabScrollView") || !RBKind(_bottom,@"BBPhoneTabBar") ||
        ![_pager isKindOfClass:UIScrollView.class] || ![_search isKindOfClass:UIControl.class] ||
        !_bottom.window || !_channels.window || !_pager.window || !_search.window ||
        _bottom.hidden || _bottom.alpha<0.05 || _channels.hidden ||
        _home.view.window!=_bottom.window || _pager.superview!=_channels.superview) return NO;
    if (![_channels respondsToSelector:@selector(items)] || ![_bottom respondsToSelector:@selector(items)] ||
        ![_channels respondsToSelector:@selector(selectIndex)] || ![_bottom respondsToSelector:@selector(selectIndex)]) return NO;
    if ((_search.hidden || !RBAction(_search)) &&
        (!_compactSearch || _compactSearch.hidden || !RBAction(_compactSearch))) return NO;
    if (!_mounted && _search.alpha<0.05 && !RBAction(_compactSearch)) return NO;
    return YES;
}

- (NSArray *)readTitles:(NSArray *)items {
    NSMutableArray *titles=[NSMutableArray array];
    NSArray *defaults=@[@"直播",@"推荐",@"热门",@"动画",@"影视"];
    for (UIControl *item in items) {
        if (!RBKind(item,@"BFCTabItem")) return nil;
        UILabel *label=(id)RBFind(item,UILabel.class,5);
        NSString *text=label.text.length ? label.text : item.accessibilityLabel;
        if (!text.length && items.count==defaults.count) text=defaults[titles.count];
        if (!text.length) return nil;
        [titles addObject:text];
    }
    return titles;
}

- (void)layoutStrip:(NSArray *)items selected:(NSInteger)selected {
    CGFloat w=_strip.bounds.size.width;
    BOOL changed= ![_sourceItems isEqualToArray:items];
    if (changed) {
        for (UIView *v in _strip.subviews) if ([v isKindOfClass:UIButton.class]) [v removeFromSuperview];
        _sourceItems=[items copy];
        _previous=-1;
        for (NSUInteger i=0;i<items.count;i++) {
            UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
            button.tag=i;
            [button setTitle:_titles[i] forState:UIControlStateNormal];
            [button setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateNormal];
            [button setTitleColor:RBAccent() forState:UIControlStateSelected];
            [button addTarget:self action:@selector(selectChannel:) forControlEvents:UIControlEventTouchUpInside];
            [_strip addSubview:button];
        }
    }
    CGFloat minCell=(items.count==5 && w>=196 && w<226)?38:44;
    CGFloat cell=MAX(minCell,(w-6)/items.count),x=3;
    CGRect target=CGRectZero;
    for (UIView *v in _strip.subviews) {
        if (![v isKindOfClass:UIButton.class]) continue;
        UIButton *button=(UIButton *)v;
        NSInteger i=button.tag;
        UIControl *original=items[i];
        BOOL active=i==selected;
        button.enabled=original.enabled;
        button.selected=active;
        button.accessibilityValue=original.accessibilityValue;
        UIFont *font=[UIFont systemFontOfSize:minCell<44?13:14 weight:active?UIFontWeightSemibold:UIFontWeightMedium];
        if (![button.titleLabel.font isEqual:font]) button.titleLabel.font=font;
        CGFloat span=MAX(cell,ceil([button.titleLabel sizeThatFits:CGSizeMake(300,44)].width)+10);
        RBPlace(button,CGRectMake(x,0,span,44));
        if (active) target=CGRectMake(x,5,span,34);
        x+=span;
    }
    CGSize content=CGSizeMake(x+3,44);
    BOOL resized=!CGSizeEqualToSize(content,_strip.contentSize);
    if (resized) _strip.contentSize=content;
    if (!CGRectIsEmpty(target)) {
        RBHighlight(_lens,target);
        if (selected!=_previous || resized) {
            [_strip scrollRectToVisible:CGRectInset(target,-3,0) animated:_previous>=0 && !UIAccessibilityIsReduceMotionEnabled()];
            _previous=selected;
        }
    }
}

- (BOOL)render {
    UIView *host=_home.view;
    if (![self ready]) return NO;
    NSArray *items=_channels.items;
    NSArray *bottom=_bottom.items;
    NSInteger selected=_channels.selectIndex, mainIndex=_bottom.selectIndex;
    if (![items isKindOfClass:NSArray.class] || items.count<5 || items.count>20 ||
        ![bottom isKindOfClass:NSArray.class] || bottom.count!=4 ||
        selected<0 || selected>=(NSInteger)items.count || mainIndex!=0) return NO;
    for (UIView *v in bottom)
        if (!RBKind(v,@"BBPhoneTabBarItem") || v.superview!=_bottom || v.hidden ||
            !CGAffineTransformIsIdentity(v.transform) || CGRectIsEmpty(v.bounds)) return NO;
    for (UIView *v in _bottom.subviews)
        if (RBKind(v,@"BBPhoneTabBarPublishItem") && !v.hidden && v.alpha>0.05) return NO;
    NSArray *titles=_titles;
    if (![_sourceItems isEqualToArray:items] || _ticks%10==0) {
        titles=[self readTitles:items];
        if (!titles.count) return NO;
        if (![titles isEqualToArray:_titles]) _sourceItems=nil;
    }
    CGFloat width=host.bounds.size.width, safe=host.safeAreaInsets.top;
    CGFloat bh=_bottom.bounds.size.height,bw=_bottom.bounds.size.width;
    if (width<320 || width>host.bounds.size.height || bw<320 || bh<46 || bh>150 ||
        UIContentSizeCategoryIsAccessibilityCategory(host.traitCollection.preferredContentSizeCategory)) return NO;
    CGRect original=[_channels convertRect:_channels.bounds toView:host];
    CGRect search=[_search convertRect:_search.bounds toView:host];
    if (original.size.height<16 || original.size.height>90 || original.origin.y>safe+105 ||
        !CGAffineTransformIsIdentity(_pager.transform)) return NO;
    // Expanded: use precisely the old search slot. Folded: use the original tab row.
    BOOL expanded=CGRectGetMidY(search)>=safe+12 && search.size.width>90 &&
                  CGRectGetMidY(search)<CGRectGetMidY(original)-14 && !_search.hidden;
    CGFloat y=MAX(safe,(expanded?CGRectGetMidY(search):CGRectGetMidY(original))-22);
    CGFloat left=expanded?MAX(6,CGRectGetMinX(search)):12;
    CGFloat right=expanded?MIN(width-6,CGRectGetMaxX(search)):width-12;
    BOOL category=_category && !_category.hidden && _category.alpha>0.01 && RBAction(_category);
    if (_category && !_category.hidden && _category.enabled && !RBAction(_category) &&
        _more && !_more.hidden && _more.bounds.size.width>8) return NO;
    if (_more && !_more.hidden && _more.bounds.size.width>8 &&
        !_category && !_compactSearch && _more.subviews.count) return NO;
    CGFloat w=right-left-(category?38:0);
    if (w<105) return NO;

    if (!_mounted) [self mount];
    _folded=!expanded;
    _titles=titles;
    [self conceal:_search];
    [self conceal:_channels];
    [self conceal:_background];
    [self conceal:_more];
    RBPlace(_row,CGRectMake(left,y,right-left,44));
    _categoryIcon.hidden=!category;
    RBPlace(_categoryIcon,CGRectMake(w,0,38,44));
    RBCapsule(_plate,CGRectMake(0,2,w,40));
    RBPlace(_strip,CGRectMake(0,0,w,44));
    [self layoutStrip:items selected:selected];

    // The pager and tab strip are siblings. Move only the top edge of the pager.
    CGRect page=[_pageFrame baseline:_pager];
    CGFloat edge=[host convertPoint:CGPointMake(0,y+44) toView:_pager.superview].y;
    CGFloat delta=RBExpandPage(page.origin.y,page.size.height,edge,original.size.height);
    page.origin.y-=delta; page.size.height+=delta;
    [_pageFrame apply:page centered:NO];

    RBGeometry g=RBLayout(bw,bh,_bottom.window.safeAreaInsets.bottom);
    [self conceal:RBObject(_bottom,@"bgImgView")];
    [self conceal:RBObject(_bottom,@"topLine")];
    RBCapsule(_group,CGRectMake(g.x,g.y,g.group,g.h));
    for (NSUInteger i=0;i<4;i++) {
        RBFrame *slot=_slots[i];
        [slot baseline:bottom[i]];
        [slot apply:CGRectMake(g.x+5+i*g.slot,g.y,g.slot,g.h) centered:YES];
    }
    // Preserve the original follow/dynamic route and badge. Change only its visible caption.
    UILabel *follow=RBObject(bottom[1],@"titleLabel");
    if ([follow isKindOfClass:UILabel.class] && [follow.text isEqualToString:@"动态"]) {
        if (_followLabel!=follow && [_followLabel.text isEqualToString:@"关注"]) _followLabel.text=_followOriginal;
        _followLabel=follow; _followOriginal=follow.text;
        follow.text=@"关注";
    }
    RBHighlight(_tabLens,CGRectMake(5+mainIndex*g.slot,4,g.slot,g.h-8));
    CGRect circle=CGRectMake(g.searchX,g.y,g.h,g.h);
    RBCapsule(_circle,circle); RBPlace(_magnifier,circle);
    return YES;
}
- (void)refresh {
    if (UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return;
    if (!_home.viewIfLoaded.window) {
        [self unmount]; return;
    }
    _ticks++;
    if (!_channels.window || !_bottom.window || !_search.window || !_pager.window || _ticks%12==1)
        [self discover];
    if (![self render]) [self unmount];
}
- (void)start {
    if (_timer.valid) { [self refresh]; return; }
    __weak RBSession *weakSelf=self;
    _timer=[NSTimer timerWithTimeInterval:0.125 repeats:YES block:^(NSTimer *timer) {
        RBSession *current=weakSelf;
        if (!current.home) { [timer invalidate]; return; }
        [current refresh];
    }];
    _timer.tolerance=0.025;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self refresh];
}
@end

// Scope all lifecycle observations to BBListHome.HomeViewController, including inherited methods.
static char RBKey;
static void RBObserve(Class cls,SEL selector,BOOL entering) {
    Method method=class_getInstanceMethod(cls,selector);
    if (!method) return;
    IMP previous=method_getImplementation(method);
    IMP callback=imp_implementationWithBlock(^(UIViewController *controller,BOOL animated){
        ((void (*)(id,SEL,BOOL))previous)(controller,selector,animated);
        RBSession *s=objc_getAssociatedObject(controller,&RBKey);
        if (entering) {
            if (!s) {
                s=[RBSession new]; s.home=controller;
                objc_setAssociatedObject(controller,&RBKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [s start];
        } else {
            [s stop];
            objc_setAssociatedObject(controller,&RBKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
    class_replaceMethod(cls,selector,callback,method_getTypeEncoding(method));
}

__attribute__((constructor)) static void RBInstall(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 15) return;
        NSBundle *app=NSBundle.mainBundle;
        if (![[app objectForInfoDictionaryKey:@"CFBundleVersion"] isEqual:@"90400100"] ||
            ![[app objectForInfoDictionaryKey:@"CFBundleExecutable"] isEqual:@"bili-universal"]) return;
        Class cls=NSClassFromString(RBHomeClass);
        if (![cls isSubclassOfClass:UIViewController.class]) return;
        RBObserve(cls,@selector(viewDidAppear:),YES);
        RBObserve(cls,@selector(viewDidDisappear:),NO);
    });
}
