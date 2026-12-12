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
    CGFloat baseWidth = MIN(width * (landscape ? 0.86 : 0.94), 1420.0);
    CGFloat baseHeight = MIN(height * (landscape ? 0.74 : 0.78), 980.0);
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

        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        id savedScale = [defaults objectForKey:@"FBBrowserSizeScale"];
        _sizeScale = savedScale ? MIN(1.20, MAX(0.55, [savedScale doubleValue])) : 1.0;
        id panelX = [defaults objectForKey:@"FBBrowserPanelCenterX"];
        id panelY = [defaults objectForKey:@"FBBrowserPanelCenterY"];
        id launcherX = [defaults objectForKey:@"FBBrowserLauncherCenterX"];
        id launcherY = [defaults objectForKey:@"FBBrowserLauncherCenterY"];
        _panelCenterXRatio = panelX ? MIN(0.95, MAX(0.05, [panelX doubleValue])) : 0.50;
        _panelCenterYRatio = panelY ? MIN(0.95, MAX(0.05, [panelY doubleValue])) : 0.42;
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
    self.panel.backgroundColor = FBColor(28, 29, 34, 255);
    self.panel.layer.cornerRadius = 24.0;
    self.panel.layer.borderWidth = 2.0;
    self.panel.layer.borderColor = FBColor(238, 188, 66, 255).CGColor;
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
    self.toolbarScroll.backgroundColor = FBColor(31, 33, 39, 255);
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

    self.backButton = [self buttonWithTitle:@"‹" width:38 background:FBColor(49, 53, 64, 255) action:@selector(goBack)];
    self.forwardButton = [self buttonWithTitle:@"›" width:38 background:FBColor(49, 53, 64, 255) action:@selector(goForward)];
    self.reloadButton = [self buttonWithTitle:@"↻" width:42 background:FBColor(49, 53, 64, 255) action:@selector(reloadPage)];
    self.addressField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.addressField.backgroundColor = FBColor(15, 17, 22, 255);
    self.addressField.textColor = FBColor(245, 247, 250, 255);
    self.addressField.tintColor = FBColor(95, 178, 255, 255);
    self.addressField.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightRegular];
    self.addressField.borderStyle = UITextBorderStyleNone;
    self.addressField.layer.cornerRadius = 11.0;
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
    [self.addressField.widthAnchor constraintEqualToConstant:260.0].active = YES;
    [self.addressField.heightAnchor constraintEqualToConstant:42.0].active = YES;
    self.goButton = [self buttonWithTitle:@"Đi" width:42 background:FBColor(38, 91, 160, 255) action:@selector(openAddress)];
    self.bookmarkButton = [self buttonWithTitle:@"★" width:40 background:FBColor(69, 58, 35, 255) action:@selector(toggleBookmark)];
    self.hideButton = [self buttonWithTitle:@"Ẩn phím" width:70 background:FBColor(54, 58, 68, 255) action:@selector(hideKeyboard)];
    self.soundButton = [self buttonWithTitle:@"Âm: Web" width:72 background:FBColor(35, 77, 66, 255) action:@selector(toggleMute)];
    self.blockButton = [self buttonWithTitle:@"QC" width:42 background:FBColor(35, 77, 66, 255) action:@selector(toggleAdBlock)];
    self.pipButton = [self buttonWithTitle:@"PiP nhỏ" width:62 background:FBColor(26, 119, 78, 255) action:@selector(toggleMiniMode)];
    self.smallerButton = [self buttonWithTitle:@"−" width:36 background:FBColor(64, 69, 80, 255) action:@selector(decreaseBrowserSize)];
    self.largerButton = [self buttonWithTitle:@"＋" width:36 background:FBColor(64, 69, 80, 255) action:@selector(increaseBrowserSize)];
    self.menuButton = [self buttonWithTitle:@"Menu" width:54 background:FBColor(54, 58, 68, 255) action:@selector(showMenu)];
    self.closeButton = [self buttonWithTitle:@"✕" width:42 background:FBColor(148, 39, 47, 255) action:@selector(hideBrowser)];

    NSArray<UIView *> *items = @[
        self.backButton, self.forwardButton, self.reloadButton, self.addressField,
        self.goButton, self.bookmarkButton, self.hideButton, self.soundButton,
        self.blockButton, self.pipButton, self.smallerButton, self.largerButton,
        self.menuButton, self.closeButton
    ];
    for (UIView *item in items) [self.toolbarStack addArrangedSubview:item];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progressTintColor = FBColor(67, 190, 236, 255);
    self.progressView.trackTintColor = FBColor(45, 48, 55, 255);
    self.progressView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.progressView];

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.allowsInlineMediaPlayback = YES;
    configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.allowsBackForwardNavigationGestures = YES;
    self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:self.webView];
    [self.webView addObserver:self forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew context:NULL];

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

        [self.webView.topAnchor constraintEqualToAnchor:self.progressView.bottomAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor]
    ]];

    self.launcherButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.launcherButton setTitle:@"WEB" forState:UIControlStateNormal];
    [self.launcherButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.launcherButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    self.launcherButton.backgroundColor = FBColor(30, 111, 168, 245);
    self.launcherButton.layer.cornerRadius = 27.0;
    self.launcherButton.layer.borderWidth = 1.5;
    self.launcherButton.layer.borderColor = FBColor(238, 188, 66, 255).CGColor;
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
    [self.webView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"https://www.google.com"]]];
    self.panel.hidden = NO;
}

- (void)dealloc {
    @try {
        [self.webView removeObserver:self forKeyPath:@"estimatedProgress"];
    } @catch (__unused NSException *exception) {
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (object == self.webView && [keyPath isEqualToString:@"estimatedProgress"]) {
        CGFloat progress = self.webView.estimatedProgress;
        self.progressView.progress = progress;
        self.progressView.hidden = progress >= 1.0;
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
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
    if (webView.URL.absoluteString.length) self.addressField.text = webView.URL.absoluteString;
    [self updateNavigationButtons];
    [self applyBrowserPreferences];
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    self.progressView.hidden = NO;
    self.progressView.progress = 0.08;
    [self updateNavigationButtons];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self updateNavigationButtons];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self updateNavigationButtons];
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
    if (!navigationAction.targetFrame || !navigationAction.targetFrame.isMainFrame) {
        if (navigationAction.request.URL) [self.webView loadRequest:navigationAction.request];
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
