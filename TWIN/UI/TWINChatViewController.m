#import "TWINChatViewController.h"
#import "TWINChatManager.h"
#import "TWINOAuthManager.h"
#import "TWINTheme.h"

@interface TWINChatViewController () <TWINChatManagerDelegate>
@property (nonatomic, strong) TWINChatManager *chatManager;
@property (nonatomic, strong) UITextView *messagesView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray<NSString *> *messages;
@end

@implementation TWINChatViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    self.messages = [NSMutableArray array];
    self.chatManager = [[TWINChatManager alloc] init];
    self.chatManager.delegate = self;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = [NSString stringWithFormat:@"Чат · %@", self.channelLogin ?: @""];
    title.textColor = TWINColorTextPrimary();
    title.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
    title.numberOfLines = 1;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setTitle:@"Готово" forState:UIControlStateNormal];
    [close setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(closeChat) forControlEvents:UIControlEventTouchUpInside];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.text = @"Чат не подключён.";
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.statusLabel.numberOfLines = 2;

    self.messagesView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.messagesView.translatesAutoresizingMaskIntoConstraints = NO;
    self.messagesView.backgroundColor = TWINColorSurface();
    self.messagesView.textColor = TWINColorTextPrimary();
    self.messagesView.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    self.messagesView.editable = NO;
    self.messagesView.selectable = YES;
    self.messagesView.layer.cornerRadius = 13.0;
    self.messagesView.text = @"Сообщения появятся здесь.";
    self.messagesView.textContainerInset = UIEdgeInsetsMake(12.0, 10.0, 12.0, 10.0);

    [self.view addSubview:title];
    [self.view addSubview:close];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.messagesView];

    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        [title.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-8.0],
        [close.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [close.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.statusLabel.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.messagesView.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:10.0],
        [self.messagesView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.messagesView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [self.messagesView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-10.0]
    ]];

    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINChatEnabled"];
    if (!enabled) {
        self.statusLabel.text = @"Чат выключен. Включи «Чат трансляций» в настройках TWIN.";
        return;
    }

    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    NSString *username = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserLogin"];
    if (token.length == 0 || username.length == 0) {
        self.statusLabel.text = @"Для чата нужно войти через Twitch с разрешением chat:read. Сначала настрой Client ID.";
        return;
    }
    [self.chatManager startWithChannel:self.channelLogin username:username accessToken:token];
}

- (void)chatManager:(TWINChatManager *)manager didReceiveMessageFromUser:(NSString *)username text:(NSString *)text {
    NSString *line = [NSString stringWithFormat:@"%@: %@", username, text];
    [self.messages addObject:line];
    if (self.messages.count > 80) {
        [self.messages removeObjectsInRange:NSMakeRange(0, self.messages.count - 80)];
    }
    self.messagesView.text = [self.messages componentsJoinedByString:@"\n"];
    [self.messagesView scrollRangeToVisible:NSMakeRange(self.messagesView.text.length, 0)];
}

- (void)chatManager:(TWINChatManager *)manager didUpdateStatus:(NSString *)status {
    self.statusLabel.text = status;
}

- (void)closeChat {
    [self.chatManager stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.chatManager stop];
    self.chatManager.delegate = nil;
}

@end
