#import "TWINChatViewController.h"
#import "TWINChatManager.h"
#import "TWINOAuthManager.h"
#import "TWINTheme.h"

@interface TWINChatViewController () <TWINChatManagerDelegate, UITextFieldDelegate>
@property (nonatomic, strong) TWINChatManager *chatManager;
@property (nonatomic, strong) UITextView *messagesView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *reconnectButton;
@property (nonatomic, strong) UITextField *messageInput;
@property (nonatomic, strong) UIButton *sendButton;
@property (nonatomic, strong) NSLayoutConstraint *inputBottomConstraint;
@property (nonatomic, strong) NSMutableArray<NSAttributedString *> *messages;
@property (nonatomic, assign) BOOL sendInProgress;
@property (nonatomic, assign) BOOL chatIsConnected;
@property (nonatomic, assign) BOOL canSendChatMessages;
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
    close.accessibilityLabel = @"Закрыть чат";
    [close setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(closeChat) forControlEvents:UIControlEventTouchUpInside];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.text = @"Чат не подключён.";
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.statusLabel.numberOfLines = 2;

    self.reconnectButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.reconnectButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.reconnectButton setTitle:@"Повторить" forState:UIControlStateNormal];
    self.reconnectButton.accessibilityLabel = @"Переподключиться к чату";
    [self.reconnectButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.reconnectButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    [self.reconnectButton addTarget:self action:@selector(reconnectChat) forControlEvents:UIControlEventTouchUpInside];
    self.reconnectButton.hidden = YES;

    self.messagesView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.messagesView.translatesAutoresizingMaskIntoConstraints = NO;
    self.messagesView.backgroundColor = TWINColorSurface();
    self.messagesView.textColor = TWINColorTextPrimary();
    self.messagesView.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    self.messagesView.editable = NO;
    self.messagesView.selectable = YES;
    self.messagesView.dataDetectorTypes = UIDataDetectorTypeLink;
    self.messagesView.linkTextAttributes = @{
        NSForegroundColorAttributeName: TWINColorPurple(),
        NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle)
    };
    self.messagesView.layer.cornerRadius = 13.0;
    self.messagesView.text = @"Сообщения появятся здесь.";
    self.messagesView.textContainerInset = UIEdgeInsetsMake(12.0, 10.0, 12.0, 10.0);

    self.messageInput = [[UITextField alloc] initWithFrame:CGRectZero];
    self.messageInput.translatesAutoresizingMaskIntoConstraints = NO;
    self.messageInput.backgroundColor = TWINColorSurface();
    self.messageInput.textColor = TWINColorTextPrimary();
    self.messageInput.tintColor = TWINColorPurple();
    self.messageInput.font = [UIFont systemFontOfSize:14.0];
    self.messageInput.placeholder = @"Написать сообщение…";
    self.messageInput.accessibilityLabel = @"Текст сообщения";
    self.messageInput.accessibilityHint = @"Введи сообщение для отправки в чат Twitch";
    self.messageInput.returnKeyType = UIReturnKeySend;
    self.messageInput.delegate = self;
    self.messageInput.layer.cornerRadius = 11.0;
    self.messageInput.layer.masksToBounds = YES;
    self.messageInput.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    self.messageInput.leftViewMode = UITextFieldViewModeAlways;

    self.sendButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.sendButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.sendButton setTitle:@"Отправить" forState:UIControlStateNormal];
    self.sendButton.accessibilityLabel = @"Отправить сообщение";
    self.sendButton.accessibilityHint = @"Отправляет введённый текст в чат";
    [self.sendButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.sendButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    [self.sendButton addTarget:self action:@selector(sendChatMessage) forControlEvents:UIControlEventTouchUpInside];

    [self.view addSubview:title];
    [self.view addSubview:close];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.reconnectButton];
    [self.view addSubview:self.messagesView];
    [self.view addSubview:self.messageInput];
    [self.view addSubview:self.sendButton];

    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        [title.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-8.0],
        [close.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [close.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.statusLabel.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.reconnectButton.leadingAnchor constant:-8.0],
        [self.reconnectButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.reconnectButton.centerYAnchor constraintEqualToAnchor:self.statusLabel.centerYAnchor],
        [self.messagesView.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:10.0],
        [self.messagesView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.messagesView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [self.messagesView.bottomAnchor constraintEqualToAnchor:self.messageInput.topAnchor constant:-10.0],
        [self.messageInput.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.messageInput.trailingAnchor constraintEqualToAnchor:self.sendButton.leadingAnchor constant:-8.0],
        [self.messageInput.heightAnchor constraintEqualToConstant:42.0],
        [self.sendButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12.0],
        [self.sendButton.centerYAnchor constraintEqualToAnchor:self.messageInput.centerYAnchor],
        [self.sendButton.widthAnchor constraintEqualToConstant:86.0]
    ]];
    self.inputBottomConstraint = [self.messageInput.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-10.0];
    self.inputBottomConstraint.active = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillChangeFrame:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];

    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINChatEnabled"];
    if (!enabled) {
        self.statusLabel.text = @"Чат выключен. Включи «Чат трансляций» в настройках TWIN.";
        self.messageInput.enabled = NO;
        self.sendButton.enabled = NO;
        return;
    }

    NSArray *grantedScopes = [[NSUserDefaults standardUserDefaults] arrayForKey:@"TWINGrantedOAuthScopes"];
    self.canSendChatMessages = [grantedScopes containsObject:@"chat:edit"];
    self.chatIsConnected = NO;
    self.sendButton.enabled = NO;
    if (![grantedScopes containsObject:@"chat:read"]) {
        self.statusLabel.text = @"Нет разрешения chat:read. Выйди из Twitch и войди снова, чтобы подключить чат.";
        self.reconnectButton.hidden = YES;
        self.messageInput.enabled = NO;
        self.sendButton.enabled = NO;
        return;
    }
    if (!self.canSendChatMessages) {
        self.statusLabel.text = @"Чтение чата доступно, но отправка требует chat:edit. Выйди из Twitch и войди снова, чтобы выдать разрешение.";
        self.messageInput.enabled = NO;
        self.sendButton.enabled = NO;
    }
    [self startChatConnection];
}

- (void)startChatConnection {
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    NSString *username = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserLogin"];
    if (token.length == 0 || username.length == 0) {
        self.statusLabel.text = @"Для чата нужно войти через Twitch с разрешением chat:read и chat:edit. Сначала настрой Client ID.";
        self.reconnectButton.hidden = YES;
        self.messageInput.enabled = NO;
        self.sendButton.enabled = NO;
        return;
    }
    self.chatIsConnected = NO;
    self.sendButton.enabled = NO;
    self.reconnectButton.hidden = YES;
    [self.chatManager startWithChannel:self.channelLogin username:username accessToken:token];
}


- (void)sendChatMessage {
    if (self.sendInProgress || !self.canSendChatMessages || !self.chatIsConnected || !self.messageInput.enabled) return;

    NSString *enteredText = self.messageInput.text ?: @"";
    NSString *message = [enteredText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (message.length == 0) return;

    self.sendInProgress = YES;
    self.sendButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [self.chatManager sendMessage:message completion:^(NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        strongSelf.sendInProgress = NO;
        strongSelf.sendButton.enabled = strongSelf.messageInput.enabled &&
            strongSelf.canSendChatMessages && strongSelf.chatIsConnected;
        if (error) {
            strongSelf.statusLabel.text = error.localizedDescription;
            return;
        }

        [strongSelf appendLocalMessage:message];
        // Do not erase a new draft typed while the previous message was being sent.
        if ([strongSelf.messageInput.text isEqualToString:enteredText]) {
            strongSelf.messageInput.text = @"";
            [strongSelf.messageInput resignFirstResponder];
        }
    }];
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    NSString *current = textField.text ?: @"";
    if (range.location > current.length || NSMaxRange(range) > current.length) return NO;

    NSUInteger newLength = current.length - range.length + string.length;
    if (newLength > 500) return NO;

    NSCharacterSet *lineBreaks = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    return [string rangeOfCharacterFromSet:lineBreaks].location == NSNotFound;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendChatMessage];
    return YES;
}

- (void)keyboardWillChangeFrame:(NSNotification *)notification {
    CGRect endFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect localFrame = [self.view convertRect:endFrame fromView:nil];
    CGFloat overlap = MAX(0.0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(localFrame));
    CGFloat safeBottom = self.view.safeAreaInsets.bottom;
    self.inputBottomConstraint.constant = -(MAX(0.0, overlap - safeBottom) + 10.0);
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.inputBottomConstraint.constant = -10.0;
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)reconnectChat {
    self.chatIsConnected = NO;
    self.sendButton.enabled = NO;
    [self.chatManager stop];
    [self startChatConnection];
}

- (UIColor *)chatColorFromHexString:(NSString *)hexString {
    if (hexString.length != 7 || ![hexString hasPrefix:@"#"]) return TWINColorPurple();
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:[hexString substringFromIndex:1]];
    if (![scanner scanHexInt:&value]) return TWINColorPurple();
    return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                           green:((value >> 8) & 0xFF) / 255.0
                            blue:(value & 0xFF) / 255.0
                           alpha:1.0];
}

- (void)chatManager:(TWINChatManager *)manager didReceiveMessageFromUser:(NSString *)username displayName:(NSString *)displayName color:(NSString *)color badges:(NSArray<NSString *> *)badges text:(NSString *)text {
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] init];
    NSDictionary *nameAttributes = @{
        NSForegroundColorAttributeName: [self chatColorFromHexString:color ?: @""],
        NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]
    };
    if (badges.count > 0) {
        NSMutableArray<NSString *> *badgeLabels = [NSMutableArray array];
        NSDictionary *labels = @{@"broadcaster":@"ВЕД", @"moderator":@"МОД", @"vip":@"VIP", @"subscriber":@"SUB", @"founder":@"ОСН"};
        for (NSString *badge in badges) {
            NSString *label = labels[badge];
            if (label) [badgeLabels addObject:label];
        }
        if (badgeLabels.count > 0) {
            NSAttributedString *badgeText = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"[%@] ", [badgeLabels componentsJoinedByString:@" · "]]
                attributes:@{NSForegroundColorAttributeName:TWINColorPurple(), NSFontAttributeName:[UIFont systemFontOfSize:10.0 weight:UIFontWeightBold]}];
            [line appendAttributedString:badgeText];
        }
    }
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@: ", displayName.length ? displayName : username] attributes:nameAttributes]];
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:@{NSForegroundColorAttributeName:TWINColorTextPrimary(), NSFontAttributeName:[UIFont systemFontOfSize:13.0]}]];
    [self appendChatLine:line];
}

- (void)appendLocalMessage:(NSString *)message {
    NSString *login = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserLogin"] ?: @"Вы";
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] init];
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"Вы (%@): ", login]
        attributes:@{NSForegroundColorAttributeName:TWINColorPurple(), NSFontAttributeName:[UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold]}]];
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:message
        attributes:@{NSForegroundColorAttributeName:TWINColorTextPrimary(), NSFontAttributeName:[UIFont systemFontOfSize:13.0]}]];
    [self appendChatLine:line];
}

- (void)appendChatLine:(NSAttributedString *)line {
    BOOL wasAtBottom = (self.messages.count == 0 || self.messagesView.contentSize.height <= self.messagesView.bounds.size.height + 16.0);
    if (!wasAtBottom) {
        CGFloat bottomDistance = self.messagesView.contentSize.height -
            (self.messagesView.contentOffset.y + self.messagesView.bounds.size.height - self.messagesView.contentInset.bottom);
        wasAtBottom = (bottomDistance <= 36.0);
    }

    [self.messages addObject:line];
    if (self.messages.count > 25) {
        [self.messages removeObjectsInRange:NSMakeRange(0, self.messages.count - 25)];
    }
    NSMutableAttributedString *history = [[NSMutableAttributedString alloc] init];
    for (NSAttributedString *message in self.messages) {
        if (history.length > 0) [history appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
        [history appendAttributedString:message];
    }
    self.messagesView.attributedText = history;
    if (wasAtBottom) {
        [self.messagesView scrollRangeToVisible:NSMakeRange(self.messagesView.text.length, 0)];
    }
}

- (void)chatManager:(TWINChatManager *)manager didUpdateStatus:(NSString *)status {
    self.statusLabel.text = status ?: @"";
    if ([status localizedCaseInsensitiveContainsString:@"отклонил вход"]) {
        self.chatIsConnected = NO;
        self.messageInput.enabled = NO;
        self.sendButton.enabled = NO;
        self.statusLabel.text = @"Twitch не принял текущую авторизацию. Закрой чат и повторно войди в аккаунт на вкладке «Профиль».";
        self.reconnectButton.hidden = YES;
        return;
    }
    if ([status localizedCaseInsensitiveContainsString:@"Чат подключён:"]) {
        self.chatIsConnected = YES;
    } else {
        NSArray<NSString *> *connectionFailures = @[
            @"Подключение к чату Twitch", @"Подключение к каналу",
            @"обновляет соединение", @"Соединение с чатом Twitch",
            @"Ошибка чтения защищённого соединения", @"Ошибка записи в защищённое соединение",
            @"Не удалось отправить данные в чат", @"Не удалось проверить TLS-сертификат",
            @"Не удалось настроить защищённое соединение", @"Не удалось открыть защищённое соединение",
            @"завершил соединение с чатом", @"не ответил за 20 секунд",
            @"слишком большой пакет"
        ];
        for (NSString *fragment in connectionFailures) {
            if ([status localizedCaseInsensitiveContainsString:fragment]) {
                self.chatIsConnected = NO;
                break;
            }
        }
    }
    self.sendButton.enabled = self.messageInput.enabled &&
        self.canSendChatMessages && self.chatIsConnected && !self.sendInProgress;

    NSArray<NSString *> *recoverableFailures = @[
        @"закрыто", @"Ошибка", @"Не удалось", @"завершил соединение",
        @"не ответил за 20 секунд", @"слишком большой пакет", @"ещё не подключён",
        @"очередь отправки"
    ];
    BOOL canReconnect = NO;
    for (NSString *fragment in recoverableFailures) {
        if ([status localizedCaseInsensitiveContainsString:fragment]) {
            canReconnect = YES;
            break;
        }
    }
    self.reconnectButton.hidden = !canReconnect;
}

- (void)closeChat {
    [self.chatManager stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.chatManager stop];
    self.chatManager.delegate = nil;
}

@end
