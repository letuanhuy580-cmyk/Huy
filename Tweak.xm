#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

#pragma mark - Helpers

static UIColor *FBColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSString *FBTrim(NSString *value) {
    NSString *normalized = value ?: @"";
    return [normalized stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@class FBBrowserManager;

#pragma mark - Passthrough overlay root

@interface FBOverlayRootView : UIView
@property (nonatomic, weak) FBBrowserManager *manager;
@end

#pragma mark - Browser manager

@interface FBBrowserManager : NSObject <UITextFieldDelegate, WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) UIWindow *hostWindow;
@property (nonatomic, strong) FBOverlayRootView *rootView;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIScrollView *toolbarScroll;
@property (nonatomic, strong) UIStackView *toolbarStack;
@property (nonatomic, strong) UITextField *addressField;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIButton *launcherButton;
@property (nonatomic, strong) UIButton *backButton;
@property (nonatomic, strong) UIButton *forwardButton;
@property (nonatomic, strong) UIButton *reloadButton;
@property (nonatomic, strong) UIButton *goButton;
@property (nonatomic, strong) UIButton *bookmarkButton;
@property (nonatomic, strong) UIButton *hideButton;
@property (nonatomic, strong) UIButton *soundButton;
@property (nonatomic, strong) UIButton *blockButton;
@property (nonatomic, strong) UIButton *pipButton;
@property (nonatomic, strong) UIButton *menuButton;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIView *dragHandleView;
@property (nonatomic, strong) UIButton *smallerButton;
@property (nonatomic, strong) UIButton *largerButton;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UIStackView *bottomBarStack;
@property (nonatomic, strong) UIButton *tabCountButton;
@property (nonatomic, strong) UIButton *newTabButton;
@property (nonatomic, strong) UIView *tabsOverlayView;
@property (nonatomic, strong) NSMutableArray<WKWebView *> *tabWebViews;
@property (nonatomic, assign) NSUInteger activeTabIndex;
@property (nonatomic, assign) BOOL isMini;
@property (nonatomic, assign) BOOL isMuted;
@property (nonatomic, assign) BOOL blocksAds;
@property (nonatomic, assign) BOOL isInstalling;
@property (nonatomic, assign) CGFloat sizeScale;
@property (nonatomic, assign) CGFloat panelCenterXRatio;
@property (nonatomic, assign) CGFloat panelCenterYRatio;
@property (nonatomic, assign) CGFloat launcherCenterXRatio;
@property (nonatomic, assign) CGFloat launcherCenterYRatio;
@property (nonatomic, assign) CGPoint dragStartPanelCenter;
@property (nonatomic, assign) CGPoint dragStartLauncherCenter;

- (WKWebView *)createNewTabWithURL:(NSString *)urlString makeActive:(BOOL)makeActive;
- (void)createNewTabFromButton;
- (void)showTabOverview;
- (void)hideTabOverview;
- (void)activateTabAtIndex:(NSUInteger)index;
- (void)closeTabAtIndex:(NSUInteger)index;
- (void)updateTabCountButton;
@end

@implementation FBOverlayRootView

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.manager && !self.manager.panel.hidden && CGRectContainsPoint(self.manager.panel.frame, point)) {
        return YES;
    }
    if (self.manager && !self.manager.launcherButton.hidden && CGRectContainsPoint(self.manager.launcherButton.frame, point)) {
        return YES;
    }
    return NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width <= 0 || height <= 0 || !self.manager || !self.manager.panel || !self.manager.launcherButton) return;

    BOOL landscape = width > height;
    CGFloat maxWidth = MAX(1.0, width - 16.0);
    CGFloat maxHeight = MAX(1.0, height - 16.0);
    CGFloat baseWidth = MIN(width * (landscape ? 0.82 : 0.88), 1420.0);
    CGFloat baseHeight = MIN(height * (landscape ? 0.68 : 0.60), 980.0);
    CGFloat miniFactor = self.manager.isMini ? 0.62 : 1.0;
    CGFloat scale = self.manager.sizeScale * miniFactor;
    CGFloat minWidth = MIN(280.0, maxWidth);
    CGFloat minHeight = MIN(190.0, maxHeight);
    CGFloat panelWidth = MIN(MAX(baseWidth * scale, minWidth), maxWidth);
    CGFloat panelHeight = MIN(MAX(baseHeight * scale, minHeight), maxHeight);

    CGFloat centerX = self.manager.panelCenterXRatio * width;
    CGFloat centerY = self.manager.panelCenterYRatio * height;
    centerX = MIN(MAX(centerX, panelWidth * 0.5 + 8.0), width - panelWidth * 0.5 - 8.0);
    centerY = MIN(MAX(centerY, panelHeight * 0.5 + 8.0), height - panelHeight * 0.5 - 8.0);
    self.manager.panel.frame = CGRectMake(centerX - panelWidth * 0.5,
                                          centerY - panelHeight * 0.5,
                                          panelWidth,
                                          panelHeight);

    CGFloat launcherSize = 54.0;
    CGFloat launcherCenterX = self.manager.launcherCenterXRatio * width;
    CGFloat launcherCenterY = self.manager.launcherCenterYRatio * height;
    launcherCenterX = MIN(MAX(launcherCenterX, launcherSize * 0.5 + 5.0), width - launcherSize * 0.5 - 5.0);
    launcherCenterY = MIN(MAX(launcherCenterY, launcherSize * 0.5 + 8.0), height - launcherSize * 0.5 - 8.0);
    self.manager.launcherButton.frame = CGRectMake(launcherCenterX - launcherSize * 0.5,
                                                    launcherCenterY - launcherSize * 0.5,
                                                    launcherSize,
                                                    launcherSize);
}

@end

#pragma mark - Browser implementation

@implementation FBBrowserManager

+ (instancetype)sharedManager {
    static FBBrowserManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[FBBrowserManager alloc] init];
    });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _isMuted = NO;
        _blocksAds = NO;
        _isMini = NO;
        _tabWebViews = [NSMutableArray array];
        _activeTabIndex = 0;

        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        id savedScale = [defaults objectForKey:@"FBBrowserSizeScale"];
        _sizeScale = savedScale ? MIN(1.20, MAX(0.55, [savedScale doubleValue])) : 1.0;
        id panelX = [defaults objectForKey:@"FBBrowserPanelCenterX"];
        id panelY = [defaults objectForKey:@"FBBrowserPanelCenterY"];
        id launcherX = [defaults objectForKey:@"FBBrowserLauncherCenterX"];
        id launcherY = [defaults objectForKey:@"FBBrowserLauncherCenterY"];
        _panelCenterXRatio = panelX ? MIN(0.95, MAX(0.05, [panelX doubleValue])) : 0.50;
        _panelCenterYRatio = panelY ? MIN(0.95, MAX(0.05, [panelY doubleValue])) : 0.50;
        _launcherCenterXRatio = launcherX ? MIN(0.95, MAX(0.05, [launcherX doubleValue])) : 0.075;
        _launcherCenterYRatio = launcherY ? MIN(0.95, MAX(0.05, [launcherY doubleValue])) : 0.50;
    }
    return self;
}

- (void)start {
    if (self.isInstalling || self.rootView) return;
    self.isInstalling = YES;
    [self attachWhenWindowIsReady:0];
}

- (UIWindow *)currentHostWindow {
    UIApplication *application = [UIApplication sharedApplication];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in application.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            if (windowScene.activationState != UISceneActivationStateForegroundActive &&
                windowScene.activationState != UISceneActivationStateForegroundInactive) continue;
            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow && !window.hidden) return window;
            }
            for (UIWindow *window in windowScene.windows) {
                if (!window.hidden && window.alpha > 0.0) return window;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (application.keyWindow && !application.keyWindow.hidden) return application.keyWindow;
    for (UIWindow *window in application.windows) {
        if (window.isKeyWindow && !window.hidden) return window;
    }
#pragma clang diagnostic pop
    return nil;
}

- (void)attachWhenWindowIsReady:(NSInteger)attempt {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [self currentHostWindow];
        if (window && window.bounds.size.width > 0 && window.bounds.size.height > 0) {
            [self installInWindow:window];
            return;
        }
        if (attempt < 30) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self attachWhenWindowIsReady:attempt + 1];
            });
        } else {
            self.isInstalling = NO;
        }
    });
}

- (UIButton *)buttonWithTitle:(NSString *)title width:(CGFloat)width background:(UIColor *)background action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:FBColor(245, 247, 250, 255) forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    button.backgroundColor = background;
    button.layer.cornerRadius = 11.0;
    button.clipsToBounds = YES;
    [button.widthAnchor constraintEqualToConstant:width].active = YES;
    [button.heightAnchor constraintEqualToConstant:42.0].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)installInWindow:(UIWindow *)window {
    if (self.rootView || !window) return;
    self.hostWindow = window;

    FBOverlayRootView *root = [[FBOverlayRootView alloc] initWithFrame:window.bounds];
    root.backgroundColor = UIColor.clearColor;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    root.manager = self;
    self.rootView = root;
    [window addSubview:root];

    self.panel = [[UIView alloc] initWithFrame:CGRectZero];
    self.panel.backgroundColor = FBColor(20, 22, 29, 255);
    self.panel.layer.cornerRadius = 24.0;
    self.panel.layer.borderWidth = 1.4;
    self.panel.layer.borderColor = FBColor(180, 195, 218, 225).CGColor;
    self.panel.layer.shadowColor = UIColor.blackColor.CGColor;
    self.panel.layer.shadowOpacity = 0.30;
    self.panel.layer.shadowRadius = 18.0;
    self.panel.layer.shadowOffset = CGSizeMake(0, 8);
    self.panel.clipsToBounds = YES;
    [root addSubview:self.panel];

    self.dragHandleView = [[UIView alloc] initWithFrame:CGRectZero];
    self.dragHandleView.backgroundColor = UIColor.clearColor;
    self.dragHandleView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.dragHandleView];
    UIView *dragPill = [[UIView alloc] initWithFrame:CGRectZero];
    dragPill.backgroundColor = FBColor(135, 141, 153, 230);
    dragPill.layer.cornerRadius = 2.5;
    dragPill.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dragHandleView addSubview:dragPill];
    UIPanGestureRecognizer *panelPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanelPan:)];
    panelPan.maximumNumberOfTouches = 1;
    panelPan.cancelsTouchesInView = NO;
    [self.dragHandleView addGestureRecognizer:panelPan];

    self.toolbarScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.toolbarScroll.backgroundColor = FBColor(35, 39, 49, 250);
    self.toolbarScroll.showsHorizontalScrollIndicator = NO;
    self.toolbarScroll.alwaysBounceHorizontal = YES;
    self.toolbarScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.toolbarScroll];

    self.toolbarStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.toolbarStack.axis = UILayoutConstraintAxisHorizontal;
    self.toolbarStack.alignment = UIStackViewAlignmentCenter;
    self.toolbarStack.distribution = UIStackViewDistributionFill;
    self.toolbarStack.spacing = 6.0;
    self.toolbarStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.toolbarScroll addSubview:self.toolbarStack];

    self.backButton = [self buttonWithTitle:@"‹" width:38 background:FBColor(43, 47, 57, 255) action:@selector(goBack)];
    self.forwardButton = [self buttonWithTitle:@"›" width:38 background:FBColor(43, 47, 57, 255) action:@selector(goForward)];
    self.reloadButton = [self buttonWithTitle:@"↻" width:38 background:FBColor(43, 47, 57, 255) action:@selector(reloadPage)];
    self.addressField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.addressField.backgroundColor = FBColor(18, 20, 26, 255);
    self.addressField.textColor = FBColor(245, 247, 250, 255);
    self.addressField.tintColor = FBColor(95, 178, 255, 255);
    self.addressField.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    self.addressField.borderStyle = UITextBorderStyleNone;
    self.addressField.layer.cornerRadius = 15.0;
    self.addressField.clipsToBounds = YES;
    self.addressField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    self.addressField.leftViewMode = UITextFieldViewModeAlways;
    self.addressField.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 1)];
    self.addressField.rightViewMode = UITextFieldViewModeAlways;
    self.addressField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.addressField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.addressField.keyboardType = UIKeyboardTypeURL;
    self.addressField.returnKeyType = UIReturnKeyGo;
    self.addressField.delegate = self;
    [self.addressField.widthAnchor constraintEqualToConstant:168.0].active = YES;
    [self.addressField.heightAnchor constraintEqualToConstant:38.0].active = YES;
    self.goButton = [self buttonWithTitle:@"Đi" width:38 background:FBColor(38, 91, 160, 255) action:@selector(openAddress)];
    self.bookmarkButton = [self buttonWithTitle:@"☆" width:36 background:FBColor(43, 47, 57, 255) action:@selector(toggleBookmark)];
    self.hideButton = [self buttonWithTitle:@"Ẩn phím" width:70 background:FBColor(54, 58, 68, 255) action:@selector(hideKeyboard)];
    self.soundButton = [self buttonWithTitle:@"Âm: Web" width:72 background:FBColor(35, 77, 66, 255) action:@selector(toggleMute)];
    self.blockButton = [self buttonWithTitle:@"QC" width:42 background:FBColor(35, 77, 66, 255) action:@selector(toggleAdBlock)];
    self.pipButton = [self buttonWithTitle:@"PiP nhỏ" width:62 background:FBColor(26, 119, 78, 255) action:@selector(toggleMiniMode)];
    self.smallerButton = [self buttonWithTitle:@"−" width:36 background:FBColor(64, 69, 80, 255) action:@selector(decreaseBrowserSize)];
    self.largerButton = [self buttonWithTitle:@"＋" width:36 background:FBColor(64, 69, 80, 255) action:@selector(increaseBrowserSize)];
    self.menuButton = [self buttonWithTitle:@"•••" width:40 background:FBColor(43, 47, 57, 255) action:@selector(showMenu)];
    self.closeButton = [self buttonWithTitle:@"×" width:38 background:FBColor(127, 43, 51, 255) action:@selector(hideBrowser)];

    NSArray<UIView *> *items = @[
        self.reloadButton, self.addressField, self.bookmarkButton,
        self.menuButton, self.closeButton
    ];
    self.toolbarStack.spacing = 5.0;
    for (UIView *item in items) [self.toolbarStack addArrangedSubview:item];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progressTintColor = FBColor(67, 190, 236, 255);
    self.progressView.trackTintColor = FBColor(45, 48, 55, 255);
    self.progressView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.progressView];

    self.bottomBar = [[UIView alloc] initWithFrame:CGRectZero];
    self.bottomBar.backgroundColor = FBColor(24, 26, 33, 250);
    self.bottomBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.bottomBar];

    self.bottomBarStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.bottomBarStack.axis = UILayoutConstraintAxisHorizontal;
    self.bottomBarStack.alignment = UIStackViewAlignmentCenter;
    self.bottomBarStack.distribution = UIStackViewDistributionFill;
    self.bottomBarStack.spacing = 8.0;
    self.bottomBarStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.bottomBar addSubview:self.bottomBarStack];

    self.newTabButton = [self buttonWithTitle:@"＋" width:38 background:FBColor(43, 47, 57, 255) action:@selector(createNewTabFromButton)];
    self.tabCountButton = [self buttonWithTitle:@"▢ 1" width:58 background:FBColor(43, 47, 57, 255) action:@selector(showTabOverview)];
    [self.bottomBarStack addArrangedSubview:self.backButton];
    [self.bottomBarStack addArrangedSubview:self.forwardButton];
    UIView *bottomSpacer = [[UIView alloc] initWithFrame:CGRectZero];
    [bottomSpacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [bottomSpacer setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.bottomBarStack addArrangedSubview:bottomSpacer];
    [self.bottomBarStack addArrangedSubview:self.newTabButton];
    [self.bottomBarStack addArrangedSubview:self.tabCountButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.dragHandleView.topAnchor constraintEqualToAnchor:self.panel.topAnchor],
        [self.dragHandleView.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.dragHandleView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [self.dragHandleView.heightAnchor constraintEqualToConstant:12.0],
        [dragPill.centerXAnchor constraintEqualToAnchor:self.dragHandleView.centerXAnchor],
        [dragPill.centerYAnchor constraintEqualToAnchor:self.dragHandleView.centerYAnchor],
        [dragPill.widthAnchor constraintEqualToConstant:38.0],
        [dragPill.heightAnchor constraintEqualToConstant:4.0],

        [self.toolbarScroll.topAnchor constraintEqualToAnchor:self.dragHandleView.bottomAnchor],
        [self.toolbarScroll.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.toolbarScroll.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [self.toolbarScroll.heightAnchor constraintEqualToConstant:58.0],

        [self.toolbarStack.leadingAnchor constraintEqualToAnchor:self.toolbarScroll.contentLayoutGuide.leadingAnchor constant:8.0],
        [self.toolbarStack.trailingAnchor constraintEqualToAnchor:self.toolbarScroll.contentLayoutGuide.trailingAnchor constant:-8.0],
        [self.toolbarStack.topAnchor constraintEqualToAnchor:self.toolbarScroll.contentLayoutGuide.topAnchor constant:7.0],
        [self.toolbarStack.bottomAnchor constraintEqualToAnchor:self.toolbarScroll.contentLayoutGuide.bottomAnchor constant:-7.0],
        [self.toolbarStack.heightAnchor constraintEqualToAnchor:self.toolbarScroll.frameLayoutGuide.heightAnchor constant:-14.0],

        [self.progressView.topAnchor constraintEqualToAnchor:self.toolbarScroll.bottomAnchor],
        [self.progressView.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [self.progressView.heightAnchor constraintEqualToConstant:2.0],

        [self.bottomBar.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.bottomBar.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [self.bottomBar.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor],
        [self.bottomBar.heightAnchor constraintEqualToConstant:48.0],
        [self.bottomBarStack.leadingAnchor constraintEqualToAnchor:self.bottomBar.leadingAnchor constant:10.0],
        [self.bottomBarStack.trailingAnchor constraintEqualToAnchor:self.bottomBar.trailingAnchor constant:-10.0],
        [self.bottomBarStack.centerYAnchor constraintEqualToAnchor:self.bottomBar.centerYAnchor],
        [self.bottomBarStack.heightAnchor constraintEqualToConstant:42.0]
    ]];

    self.launcherButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.launcherButton setTitle:@"WEB" forState:UIControlStateNormal];
    [self.launcherButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.launcherButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    self.launcherButton.backgroundColor = FBColor(30, 111, 168, 245);
    self.launcherButton.layer.cornerRadius = 27.0;
    self.launcherButton.layer.borderWidth = 1.5;
    self.launcherButton.layer.borderColor = FBColor(161, 187, 224, 235).CGColor;
    self.launcherButton.layer.shadowColor = UIColor.blackColor.CGColor;
    self.launcherButton.layer.shadowOpacity = 0.28;
    self.launcherButton.layer.shadowRadius = 8.0;
    self.launcherButton.layer.shadowOffset = CGSizeMake(0, 3);
    [self.launcherButton addTarget:self action:@selector(showBrowser) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *launcherPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleLauncherPan:)];
    launcherPan.maximumNumberOfTouches = 1;
    launcherPan.cancelsTouchesInView = YES;
    [self.launcherButton addGestureRecognizer:launcherPan];
    [root addSubview:self.launcherButton];
    self.launcherButton.hidden = YES;

    self.addressField.text = @"https://www.google.com";
    self.isInstalling = NO;
    [root setNeedsLayout];
    [root layoutIfNeeded];
    [self createNewTabWithURL:@"https://www.google.com" makeActive:YES];
    [self updateTabCountButton];
    self.panel.hidden = NO;
}

- (void)dealloc {
    for (WKWebView *tabWebView in self.tabWebViews) {
        @try {
            [tabWebView removeObserver:self forKeyPath:@"estimatedProgress"];
        } @catch (__unused NSException *exception) {
        }
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if ([object isKindOfClass:[WKWebView class]] && [keyPath isEqualToString:@"estimatedProgress"]) {
        if (object == self.webView) {
            CGFloat progress = self.webView.estimatedProgress;
            self.progressView.progress = progress;
            self.progressView.hidden = progress >= 1.0;
        }
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

#pragma mark Tab management

- (WKWebView *)createNewTabWithURL:(NSString *)urlString makeActive:(BOOL)makeActive {
    if (!self.tabWebViews) self.tabWebViews = [NSMutableArray array];

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.defaultDataStore;
    configuration.allowsInlineMediaPlayback = YES;
    configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;

    WKWebView *newWebView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    newWebView.navigationDelegate = self;
    newWebView.UIDelegate = self;
    newWebView.allowsBackForwardNavigationGestures = YES;
    newWebView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    newWebView.translatesAutoresizingMaskIntoConstraints = NO;
    newWebView.hidden = YES;
    [self.panel insertSubview:newWebView belowSubview:self.bottomBar];
    [NSLayoutConstraint activateConstraints:@[
        [newWebView.topAnchor constraintEqualToAnchor:self.progressView.bottomAnchor],
        [newWebView.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [newWebView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [newWebView.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor]
    ]];
    [self.tabWebViews addObject:newWebView];
    NSUInteger index = self.tabWebViews.count - 1;
    if (makeActive) {
        self.webView.hidden = YES;
        self.activeTabIndex = index;
        self.webView = newWebView;
        newWebView.hidden = NO;
    }
    [newWebView addObserver:self forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew context:NULL];
    if (makeActive) {
        NSURL *url = [NSURL URLWithString:(urlString.length ? urlString : @"https://www.google.com")];
        if (url) [newWebView loadRequest:[NSURLRequest requestWithURL:url]];
        self.addressField.text = url.absoluteString ?: @"https://www.google.com";
        [self updateNavigationButtons];
        [self updateTabCountButton];
    }
    return newWebView;
}

- (void)createNewTabFromButton {
    [self createNewTabWithURL:@"https://www.google.com" makeActive:YES];
    [self hideTabOverview];
}

- (void)activateTabAtIndex:(NSUInteger)index {
    if (index >= self.tabWebViews.count) return;
    if (self.webView && self.webView != self.tabWebViews[index]) self.webView.hidden = YES;
    self.activeTabIndex = index;
    self.webView = self.tabWebViews[index];
    self.webView.hidden = NO;
    self.addressField.text = self.webView.URL.absoluteString ?: @"about:blank";
    self.progressView.progress = self.webView.estimatedProgress;
    self.progressView.hidden = self.webView.estimatedProgress >= 1.0;
    [self updateNavigationButtons];
    [self updateTabCountButton];
}

- (void)closeTabAtIndex:(NSUInteger)index {
    if (index >= self.tabWebViews.count) return;
    if (self.tabWebViews.count == 1) {
        WKWebView *onlyWebView = self.tabWebViews.firstObject;
        [onlyWebView stopLoading];
        [onlyWebView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://www.google.com"]]];
        self.addressField.text = @"https://www.google.com";
        [self hideTabOverview];
        [self updateTabCountButton];
        return;
    }

    WKWebView *closingWebView = self.tabWebViews[index];
    BOOL closingActive = (closingWebView == self.webView);
    @try {
        [closingWebView removeObserver:self forKeyPath:@"estimatedProgress"];
    } @catch (__unused NSException *exception) {
    }
    [closingWebView stopLoading];
    [closingWebView removeFromSuperview];
    [self.tabWebViews removeObjectAtIndex:index];

    if (closingActive) {
        NSUInteger nextIndex = (index > 0) ? index - 1 : 0;
        self.webView = nil;
        [self activateTabAtIndex:nextIndex];
    } else if (index < self.activeTabIndex) {
        self.activeTabIndex -= 1;
    }
    [self updateTabCountButton];
    [self hideTabOverview];
    [self showTabOverview];
}

- (void)updateTabCountButton {
    if (!self.tabCountButton) return;
    [self.tabCountButton setTitle:[NSString stringWithFormat:@"▢ %lu", (unsigned long)MAX(1, self.tabWebViews.count)] forState:UIControlStateNormal];
}

- (void)hideTabOverview {
    [self.tabsOverlayView removeFromSuperview];
    self.tabsOverlayView = nil;
}

- (void)selectTabFromButton:(UIButton *)button {
    [self activateTabAtIndex:(NSUInteger)button.tag];
    [self hideTabOverview];
}

- (void)closeTabFromButton:(UIButton *)button {
    [self closeTabAtIndex:(NSUInteger)button.tag];
}

- (void)showTabOverview {
    if (!self.panel || self.tabsOverlayView) return;

    UIView *overlay = [[UIView alloc] initWithFrame:CGRectZero];
    overlay.translatesAutoresizingMaskIntoConstraints = NO;
    overlay.backgroundColor = FBColor(17, 19, 25, 248);
    self.tabsOverlayView = overlay;
    [self.panel addSubview:overlay];

    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectZero];
    heading.text = [NSString stringWithFormat:@"Các tab  ·  %lu", (unsigned long)self.tabWebViews.count];
    heading.textColor = FBColor(245, 247, 250, 255);
    heading.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    [overlay addSubview:heading];

    UIButton *addButton = [self buttonWithTitle:@"＋ Tab mới" width:94 background:FBColor(31, 108, 177, 255) action:@selector(createNewTabFromButton)];
    addButton.translatesAutoresizingMaskIntoConstraints = NO;
    [overlay addSubview:addButton];

    UIButton *dismissButton = [self buttonWithTitle:@"×" width:34 background:FBColor(49, 53, 64, 255) action:@selector(hideTabOverview)];
    dismissButton.translatesAutoresizingMaskIntoConstraints = NO;
    [overlay addSubview:dismissButton];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = YES;
    [overlay addSubview:scroll];

    UIStackView *list = [[UIStackView alloc] initWithFrame:CGRectZero];
    list.axis = UILayoutConstraintAxisVertical;
    list.alignment = UIStackViewAlignmentFill;
    list.distribution = UIStackViewDistributionFill;
    list.spacing = 8.0;
    list.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:list];

    [NSLayoutConstraint activateConstraints:@[
        [overlay.topAnchor constraintEqualToAnchor:self.progressView.bottomAnchor],
        [overlay.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [overlay.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [overlay.bottomAnchor constraintEqualToAnchor:self.bottomBar.topAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:14.0],
        [heading.centerYAnchor constraintEqualToAnchor:addButton.centerYAnchor],
        [addButton.topAnchor constraintEqualToAnchor:overlay.topAnchor constant:8.0],
        [addButton.trailingAnchor constraintEqualToAnchor:dismissButton.leadingAnchor constant:-6.0],
        [dismissButton.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-10.0],
        [dismissButton.centerYAnchor constraintEqualToAnchor:addButton.centerYAnchor],
        [scroll.topAnchor constraintEqualToAnchor:addButton.bottomAnchor constant:10.0],
        [scroll.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:10.0],
        [scroll.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-10.0],
        [scroll.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor constant:-10.0],
        [list.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [list.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [list.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [list.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [list.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor]
    ]];

    for (NSUInteger index = 0; index < self.tabWebViews.count; index++) {
        WKWebView *tab = self.tabWebViews[index];
        UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        card.backgroundColor = (index == self.activeTabIndex) ? FBColor(43, 59, 82, 255) : FBColor(36, 39, 47, 255);
        card.layer.cornerRadius = 12.0;
        card.layer.borderWidth = (index == self.activeTabIndex) ? 1.2 : 0.6;
        card.layer.borderColor = (index == self.activeTabIndex) ? FBColor(75, 153, 240, 220).CGColor : FBColor(85, 90, 102, 160).CGColor;

        NSString *title = FBTrim(tab.title);
        if (!title.length) title = tab.URL.host.length ? tab.URL.host : [NSString stringWithFormat:@"Tab %lu", (unsigned long)(index + 1)];
        NSString *subtitle = tab.URL.absoluteString ?: @"Trang mới";

        UIButton *selectButton = [UIButton buttonWithType:UIButtonTypeSystem];
        selectButton.tag = (NSInteger)index;
        selectButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        selectButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        selectButton.titleLabel.numberOfLines = 2;
        selectButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [selectButton setTitleColor:FBColor(244, 246, 250, 255) forState:UIControlStateNormal];
        [selectButton setTitle:[NSString stringWithFormat:@"%@%@\n%@", (index == self.activeTabIndex ? @"●  " : @""), title, subtitle] forState:UIControlStateNormal];
        [selectButton addTarget:self action:@selector(selectTabFromButton:) forControlEvents:UIControlEventTouchUpInside];
        selectButton.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:selectButton];

        UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        closeButton.tag = (NSInteger)index;
        [closeButton setTitle:@"×" forState:UIControlStateNormal];
        [closeButton setTitleColor:FBColor(236, 239, 244, 255) forState:UIControlStateNormal];
        closeButton.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightRegular];
        closeButton.backgroundColor = FBColor(70, 74, 84, 255);
        closeButton.layer.cornerRadius = 15.0;
        [closeButton addTarget:self action:@selector(closeTabFromButton:) forControlEvents:UIControlEventTouchUpInside];
        closeButton.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:closeButton];

        [NSLayoutConstraint activateConstraints:@[
            [card.heightAnchor constraintEqualToConstant:62.0],
            [selectButton.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
            [selectButton.trailingAnchor constraintEqualToAnchor:closeButton.leadingAnchor constant:-8.0],
            [selectButton.topAnchor constraintEqualToAnchor:card.topAnchor constant:5.0],
            [selectButton.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-5.0],
            [closeButton.widthAnchor constraintEqualToConstant:30.0],
            [closeButton.heightAnchor constraintEqualToConstant:30.0],
            [closeButton.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10.0],
            [closeButton.centerYAnchor constraintEqualToAnchor:card.centerYAnchor]
        ]];
        [list addArrangedSubview:card];
    }
}

#pragma mark Navigation

- (NSString *)searchURLForText:(NSString *)text {
    NSString *query = [FBTrim(text) stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    return [NSString stringWithFormat:@"https://www.google.com/search?q=%@", query ?: @""];
}

- (void)loadAddressText:(NSString *)rawText {
    NSString *text = FBTrim(rawText);
    if (text.length == 0) return;

    NSString *candidate = text;
    BOOL hasWhitespace = [text rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound;
    if (hasWhitespace || ([text rangeOfString:@"."].location == NSNotFound && [text rangeOfString:@"://"].location == NSNotFound)) {
        candidate = [self searchURLForText:text];
    } else if ([text rangeOfString:@"://"].location == NSNotFound) {
        candidate = [@"https://" stringByAppendingString:text];
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:candidate];
    NSString *scheme = components.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        candidate = [self searchURLForText:text];
    }
    NSURL *url = [NSURL URLWithString:candidate];
    if (!url || !url.host.length) {
        url = [NSURL URLWithString:[self searchURLForText:text]];
    }
    if (url) {
        self.addressField.text = url.absoluteString;
        [self.webView loadRequest:[NSURLRequest requestWithURL:url]];
    }
    [self.addressField resignFirstResponder];
}

- (void)openAddress {
    [self loadAddressText:self.addressField.text];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self loadAddressText:textField.text];
    return YES;
}

- (void)goBack {
    if (self.webView.canGoBack) [self.webView goBack];
}

- (void)goForward {
    if (self.webView.canGoForward) [self.webView goForward];
}

- (void)reloadPage {
    [self.webView reload];
}

- (void)updateNavigationButtons {
    self.backButton.enabled = self.webView.canGoBack;
    self.forwardButton.enabled = self.webView.canGoForward;
    self.backButton.alpha = self.backButton.enabled ? 1.0 : 0.45;
    self.forwardButton.alpha = self.forwardButton.enabled ? 1.0 : 0.45;
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    if (webView == self.webView) {
        if (webView.URL.absoluteString.length) self.addressField.text = webView.URL.absoluteString;
        [self updateNavigationButtons];
        [self applyBrowserPreferences];
    }
    [self updateTabCountButton];
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    if (webView == self.webView) {
        self.progressView.hidden = NO;
        self.progressView.progress = 0.08;
        [self updateNavigationButtons];
    }
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (webView == self.webView) [self updateNavigationButtons];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (webView == self.webView) [self updateNavigationButtons];
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    NSString *scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"about"]) {
        decisionHandler(WKNavigationActionPolicyAllow);
    } else {
        decisionHandler(WKNavigationActionPolicyCancel);
    }
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    if (navigationAction.targetFrame == nil && navigationAction.request.URL) {
        [self createNewTabWithURL:navigationAction.request.URL.absoluteString makeActive:YES];
        [self hideTabOverview];
    }
    return nil;
}

#pragma mark Floating layout, dragging and resizing

- (void)saveLayoutPreferences {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setDouble:self.sizeScale forKey:@"FBBrowserSizeScale"];
    [defaults setDouble:self.panelCenterXRatio forKey:@"FBBrowserPanelCenterX"];
    [defaults setDouble:self.panelCenterYRatio forKey:@"FBBrowserPanelCenterY"];
    [defaults setDouble:self.launcherCenterXRatio forKey:@"FBBrowserLauncherCenterX"];
    [defaults setDouble:self.launcherCenterYRatio forKey:@"FBBrowserLauncherCenterY"];
}

- (void)handlePanelPan:(UIPanGestureRecognizer *)gesture {
    if (!self.panel || !self.rootView) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.dragStartPanelCenter = self.panel.center;
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [gesture translationInView:self.rootView];
        CGPoint center = CGPointMake(self.dragStartPanelCenter.x + translation.x,
                                     self.dragStartPanelCenter.y + translation.y);
        CGFloat halfWidth = CGRectGetWidth(self.panel.bounds) * 0.5;
        CGFloat halfHeight = CGRectGetHeight(self.panel.bounds) * 0.5;
        CGFloat width = CGRectGetWidth(self.rootView.bounds);
        CGFloat height = CGRectGetHeight(self.rootView.bounds);
        center.x = MIN(MAX(center.x, halfWidth + 8.0), width - halfWidth - 8.0);
        center.y = MIN(MAX(center.y, halfHeight + 8.0), height - halfHeight - 8.0);
        self.panel.center = center;
        self.panelCenterXRatio = width > 0 ? center.x / width : 0.5;
        self.panelCenterYRatio = height > 0 ? center.y / height : 0.5;
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        [self saveLayoutPreferences];
    }
}

- (void)handleLauncherPan:(UIPanGestureRecognizer *)gesture {
    if (!self.launcherButton || !self.rootView) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.dragStartLauncherCenter = self.launcherButton.center;
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [gesture translationInView:self.rootView];
        CGPoint center = CGPointMake(self.dragStartLauncherCenter.x + translation.x,
                                     self.dragStartLauncherCenter.y + translation.y);
        CGFloat halfSize = CGRectGetWidth(self.launcherButton.bounds) * 0.5;
        CGFloat width = CGRectGetWidth(self.rootView.bounds);
        CGFloat height = CGRectGetHeight(self.rootView.bounds);
        center.x = MIN(MAX(center.x, halfSize + 5.0), width - halfSize - 5.0);
        center.y = MIN(MAX(center.y, halfSize + 8.0), height - halfSize - 8.0);
        self.launcherButton.center = center;
        self.launcherCenterXRatio = width > 0 ? center.x / width : 0.075;
        self.launcherCenterYRatio = height > 0 ? center.y / height : 0.5;
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        [self saveLayoutPreferences];
    }
}

- (void)adjustBrowserSizeBy:(CGFloat)delta {
    self.sizeScale = MIN(1.20, MAX(0.55, self.sizeScale + delta));
    [self saveLayoutPreferences];
    [UIView animateWithDuration:0.18 animations:^{
        [self.rootView setNeedsLayout];
        [self.rootView layoutIfNeeded];
    }];
}

- (void)decreaseBrowserSize {
    [self adjustBrowserSizeBy:-0.10];
}

- (void)increaseBrowserSize {
    [self adjustBrowserSizeBy:0.10];
}

- (void)resetFloatingLayout {
    self.sizeScale = 1.0;
    self.panelCenterXRatio = 0.50;
    self.panelCenterYRatio = 0.42;
    self.launcherCenterXRatio = 0.075;
    self.launcherCenterYRatio = 0.50;
    self.isMini = NO;
    [self.pipButton setTitle:@"PiP nhỏ" forState:UIControlStateNormal];
    [self saveLayoutPreferences];
    [self.rootView setNeedsLayout];
    [self.rootView layoutIfNeeded];
    [self showToast:@"Đã đặt lại kích thước và vị trí"];
}

#pragma mark Browser controls

- (void)showBrowser {
    self.panel.hidden = NO;
    self.launcherButton.hidden = YES;
    self.isMini = NO;
    [self.pipButton setTitle:@"PiP nhỏ" forState:UIControlStateNormal];
    [self.rootView setNeedsLayout];
}

- (void)hideKeyboard {
    [self.addressField resignFirstResponder];
}

- (void)hideBrowser {
    [self.addressField resignFirstResponder];
    [self hideTabOverview];
    self.panel.hidden = YES;
    self.launcherButton.hidden = NO;
    [self.launcherButton setTitle:@"WEB" forState:UIControlStateNormal];
}

- (void)toggleMiniMode {
    self.isMini = !self.isMini;
    [self.pipButton setTitle:(self.isMini ? @"Phóng" : @"PiP nhỏ") forState:UIControlStateNormal];
    [self.addressField resignFirstResponder];
    [self.rootView setNeedsLayout];
    [self.rootView layoutIfNeeded];
}

- (void)toggleMute {
    self.isMuted = !self.isMuted;
    [self.soundButton setTitle:(self.isMuted ? @"Âm: Tắt" : @"Âm: Web") forState:UIControlStateNormal];
    [self applyBrowserPreferences];
}

- (void)toggleAdBlock {
    self.blocksAds = !self.blocksAds;
    [self.blockButton setTitle:(self.blocksAds ? @"QC ✓" : @"QC") forState:UIControlStateNormal];
    [self applyBrowserPreferences];
}

- (void)applyBrowserPreferences {
    if (!self.webView) return;
    NSString *muteValue = self.isMuted ? @"true" : @"false";
    NSString *script;
    if (self.blocksAds) {
        script = @"(function(){document.querySelectorAll('audio,video').forEach(function(e){e.muted=";
        script = [script stringByAppendingFormat:@"%@;});var s=document.getElementById('__fb_qc_style');if(!s){s=document.createElement('style');s.id='__fb_qc_style';document.documentElement.appendChild(s);}s.textContent='[id*=\\\"ad\\\"],[class*=\\\"ad-\\\"],[class*=\\\"advert\\\"],.ads,.advertisement,iframe[src*=\\\"ads\\\"]{display:none!important;visibility:hidden!important}';})();", muteValue];
    } else {
        script = [NSString stringWithFormat:@"(function(){document.querySelectorAll('audio,video').forEach(function(e){e.muted=%@;});var s=document.getElementById('__fb_qc_style');if(s)s.remove();})();", muteValue];
    }
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (void)toggleBookmark {
    NSString *url = self.webView.URL.absoluteString ?: self.addressField.text;
    if (!url.length) return;
    NSMutableArray<NSString *> *bookmarks = [[[NSUserDefaults standardUserDefaults] arrayForKey:@"FBBrowserBookmarks"] mutableCopy] ?: [NSMutableArray array];
    if ([bookmarks containsObject:url]) {
        [bookmarks removeObject:url];
        [self showToast:@"Đã bỏ dấu trang"];
    } else {
        [bookmarks insertObject:url atIndex:0];
        if (bookmarks.count > 30) [bookmarks removeLastObject];
        [self showToast:@"Đã lưu dấu trang"];
    }
    [[NSUserDefaults standardUserDefaults] setObject:bookmarks forKey:@"FBBrowserBookmarks"];
}

- (UIViewController *)topViewController {
    UIViewController *controller = self.hostWindow.rootViewController;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    if ([controller isKindOfClass:[UINavigationController class]]) {
        controller = ((UINavigationController *)controller).visibleViewController;
    }
    if ([controller isKindOfClass:[UITabBarController class]]) {
        controller = ((UITabBarController *)controller).selectedViewController;
    }
    return controller;
}

- (void)presentAlert:(UIAlertController *)alert {
    UIViewController *controller = [self topViewController];
    if (!controller || controller.isBeingPresented || controller.isBeingDismissed) return;
    if (alert.popoverPresentationController) {
        alert.popoverPresentationController.sourceView = self.menuButton;
        alert.popoverPresentationController.sourceRect = self.menuButton.bounds;
    }
    [controller presentViewController:alert animated:YES completion:nil];
}

- (void)showMenu {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Trình duyệt nổi" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Tab mới" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self createNewTabWithURL:@"https://www.google.com" makeActive:YES];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Quản lý tab (%lu)", (unsigned long)self.tabWebViews.count] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self showTabOverview];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Đóng tab hiện tại" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        [self closeTabAtIndex:self.activeTabIndex];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:(self.isMuted ? @"Bật âm thanh web" : @"Tắt âm thanh web") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self toggleMute];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:(self.blocksAds ? @"Tắt lọc quảng cáo" : @"Bật lọc quảng cáo") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self toggleAdBlock];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:(self.isMini ? @"Phóng cửa sổ" : @"Thu nhỏ cửa sổ") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self toggleMiniMode];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Thu nhỏ giao diện" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self decreaseBrowserSize];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Phóng to giao diện" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self increaseBrowserSize];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Ẩn bàn phím" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self hideKeyboard];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Trang chủ Google" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self loadAddressText:@"https://www.google.com"];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Tìm bằng DuckDuckGo" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self loadAddressText:@"https://duckduckgo.com"];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Dấu trang đã lưu" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self showBookmarks];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Đặt lại vị trí và kích thước" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self resetFloatingLayout];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Xóa dữ liệu trang web" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        [self clearWebsiteData];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Đóng menu" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:menu];
}

- (void)showBookmarks {
    NSArray<NSString *> *bookmarks = [[NSUserDefaults standardUserDefaults] arrayForKey:@"FBBrowserBookmarks"] ?: @[];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Dấu trang" message:(bookmarks.count ? @"Chọn trang để mở" : @"Chưa có dấu trang nào") preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *url in [bookmarks subarrayWithRange:NSMakeRange(0, MIN(bookmarks.count, 8))]) {
        [alert addAction:[UIAlertAction actionWithTitle:url style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [self loadAddressText:url];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert];
}

- (void)clearWebsiteData {
    NSSet *types = [WKWebsiteDataStore.allWebsiteDataTypes copy];
    NSDate *fromDate = [NSDate dateWithTimeIntervalSince1970:0];
    [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:types modifiedSince:fromDate completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.webView reload];
            [self showToast:@"Đã xóa dữ liệu web"];
        });
    }];
}

- (void)showToast:(NSString *)message {
    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectZero];
    toast.text = message;
    toast.textColor = UIColor.whiteColor;
    toast.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.backgroundColor = FBColor(25, 27, 32, 235);
    toast.layer.cornerRadius = 10.0;
    toast.clipsToBounds = YES;
    toast.alpha = 0.0;
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:toast];
    [NSLayoutConstraint activateConstraints:@[
        [toast.centerXAnchor constraintEqualToAnchor:self.panel.centerXAnchor],
        [toast.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor constant:-18.0],
        [toast.heightAnchor constraintGreaterThanOrEqualToConstant:34.0],
        [toast.widthAnchor constraintGreaterThanOrEqualToConstant:150.0]
    ]];
    [UIView animateWithDuration:0.18 animations:^{ toast.alpha = 1.0; } completion:^(__unused BOOL finished) {
        [UIView animateWithDuration:0.25 delay:1.15 options:UIViewAnimationOptionCurveEaseOut animations:^{ toast.alpha = 0.0; } completion:^(__unused BOOL done) {
            [toast removeFromSuperview];
        }];
    }];
}

@end

#pragma mark - Universal IPA runtime guard

/*
 * The same compiled library can be embedded into multiple third-party IPAs.
 * A direct IPA injection loads this dylib into the app executable, so a
 * Substrate Bundle filter is not used to decide which host app runs it.
 * Keep this guard to avoid starting UIKit UI inside app extensions or system
 * daemons if a packaging tool happens to copy the library into the wrong target.
 */
static BOOL FBShouldStartInCurrentProcess(void) {
    NSBundle *bundle = [NSBundle mainBundle];
    NSDictionary *info = bundle.infoDictionary ?: @{};

    // App extensions have a separate lifecycle and must not create this overlay.
    if (info[@"NSExtension"] != nil) return NO;
    NSString *bundlePath = bundle.bundlePath.lowercaseString ?: @"";
    if ([bundlePath containsString:@".appex/"] || [bundlePath hasSuffix:@".appex"]) return NO;

    NSString *processName = NSProcessInfo.processInfo.processName.lowercaseString ?: @"";
    NSSet<NSString *> *excludedProcesses = [NSSet setWithArray:@[
        @"springboard", @"backboardd", @"mediaserverd", @"runningboardd",
        @"installd", @"amfid", @"launchd", @"lsd", @"containermanagerd"
    ]];
    if ([excludedProcesses containsObject:processName]) return NO;

    // Require a normal app bundle and UIKit/WebKit before scheduling UI creation.
    if (bundle.bundleIdentifier.length == 0) return NO;
    if (NSClassFromString(@"UIApplication") == Nil || NSClassFromString(@"WKWebView") == Nil) return NO;
    return YES;
}

#pragma mark - Entry point

__attribute__((constructor)) static void FBFloatingBrowserEntry(void) {
    @autoreleasepool {
        if (!FBShouldStartInCurrentProcess()) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[FBBrowserManager sharedManager] start];
        });
    }
}
