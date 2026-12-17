#import "TWINScreenViewController.h"
#import "TWINTheme.h"
#import "TWINPlayerViewController.h"
#import "../Services/TWINOAuthManager.h"
#import "../Services/TWINTwitchAPIClient.h"

@interface TWINScreenViewController ()
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, strong) NSMutableArray<UIView *> *followedStreamCards;
@property (nonatomic, strong) UISegmentedControl *searchTypeControl;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *streamItems;
@property (nonatomic, strong) NSMutableArray<UIView *> *liveStreamViews;
@end

@implementation TWINScreenViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    [self buildBaseLayout];
    [self buildScreenContent];
}

- (void)buildBaseLayout {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.showsVerticalScrollIndicator = NO;
    [self.view addSubview:scrollView];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];

    self.contentStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.spacing = 16.0;
    self.contentStack.alignment = UIStackViewAlignmentFill;
    [scrollView addSubview:self.contentStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:22.0],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:18.0],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-18.0],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-28.0]
    ]];
}

- (void)buildScreenContent {
    switch (self.screenType) {
        case TWINScreenTypeHome: [self buildHomeScreen]; break;
        case TWINScreenTypeFollowing: [self buildFollowingScreen]; break;
        case TWINScreenTypeSearch: [self buildSearchScreen]; break;
        case TWINScreenTypeProfile: [self buildProfileScreen]; break;
        case TWINScreenTypeSettings: [self buildSettingsScreen]; break;
    }
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (void)addHeader:(NSString *)title subtitle:(NSString *)subtitle {
    UILabel *brand = [self labelWithText:@"TWIN" size:29.0 weight:UIFontWeightBold color:TWINColorTextPrimary()];
    [self.contentStack addArrangedSubview:brand];
    [self.contentStack addArrangedSubview:[self labelWithText:title size:23.0 weight:UIFontWeightBold color:TWINColorTextPrimary()]];
    if (subtitle.length > 0) {
        [self.contentStack addArrangedSubview:[self labelWithText:subtitle size:13.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()]];
    }
}

- (UIView *)cardWithTitle:(NSString *)title detail:(NSString *)detail {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;

    UILabel *titleLabel = [self labelWithText:title size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detailLabel = [self labelWithText:detail size:13.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, detailLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 6.0;
    [card addSubview:labels];

    [NSLayoutConstraint activateConstraints:@[
        [labels.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [labels.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [labels.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [labels.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0]
    ]];
    return card;
}

- (UIButton *)primaryButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = TWINColorPurple();
    button.layer.cornerRadius = 13.0;
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    button.contentEdgeInsets = UIEdgeInsetsMake(13.0, 18.0, 13.0, 18.0);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildHomeScreen {
    [self addHeader:@"Трансляции для тебя" subtitle:@"Следи за любимыми каналами без лишнего шума."];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Твой Twitch — в одном месте"
                                                       detail:@"Поиск и личные подписки подключаются через официальный Twitch API после входа."]];
    [self.contentStack addArrangedSubview:[self labelWithText:@"БЫСТРЫЙ ДОСТУП" size:11.0 weight:UIFontWeightBold color:TWINColorTextSecondary()]];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Предпросмотр плеера"
                                                       detail:@"Открой экран будущего видеоплеера и посмотри его компоновку."]];
    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Обновить прямые эфиры" action:@selector(loadTopStreams)]];
    self.streamItems = [NSMutableArray array];
    self.liveStreamViews = [NSMutableArray array];
    if ([[TWINOAuthManager sharedManager] storedAccessToken].length > 0) {
        [self loadTopStreams];
    } else {
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Гостевой режим"
                                                           detail:@"Для поиска и списка прямых эфиров Twitch API требуется доступ к аккаунту. Войди через официальный Twitch, чтобы загрузить реальные каналы."]];
        [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Войти через Twitch" action:@selector(showOAuthNotice)]];
    }
}

- (void)buildFollowingScreen {
    [self addHeader:@"Подписки" subtitle:@"Эфиры каналов, на которые ты подписан в Twitch."];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Подключи аккаунт Twitch"
                                                       detail:@"Личные подписки доступны после официальной авторизации."]];
    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Войти через Twitch" action:@selector(showOAuthNotice)]];
    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Обновить эфиры" action:@selector(loadFollowedStreams)]];
    self.followedStreamCards = [NSMutableArray array];
    self.streamItems = [NSMutableArray array];
    self.liveStreamViews = self.followedStreamCards;
    if ([[TWINOAuthManager sharedManager] storedAccessToken].length > 0) {
        NSString *userID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"];
        if (userID.length > 0) {
            [self loadFollowedStreams];
        } else {
            [self.contentStack addArrangedSubview:[self cardWithTitle:@"Проверяем аккаунт"
                                                               detail:@"Подтверждаем сессию Twitch. Через несколько секунд можно обновить список эфиров."]];
        }
    }
}

- (void)buildSearchScreen {
    [self addHeader:@"Поиск" subtitle:@"Находи стримеров и категории Twitch."];
    self.searchTypeControl = [[UISegmentedControl alloc] initWithItems:@[@"Каналы", @"Категории"]];
    self.searchTypeControl.selectedSegmentIndex = 0;
    self.searchTypeControl.tintColor = TWINColorPurple();
    [self.contentStack addArrangedSubview:self.searchTypeControl];

    UISearchBar *searchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    searchBar.delegate = self;
    searchBar.placeholder = @"Имя стримера или игра";
    searchBar.searchBarStyle = UISearchBarStyleMinimal;
    searchBar.barStyle = UIBarStyleBlack;
    searchBar.tintColor = TWINColorPurple();
    searchBar.backgroundColor = TWINColorSurface();
    searchBar.layer.cornerRadius = 12.0;
    searchBar.clipsToBounds = YES;
    [self.contentStack addArrangedSubview:searchBar];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Поиск по Twitch"
                                                       detail:@"Введи название канала. Для реальных результатов сначала подключи аккаунт Twitch."]];
}

- (void)buildProfileScreen {
    [self addHeader:@"Профиль" subtitle:@"Твой аккаунт Twitch и настройки просмотра."];
    NSString *login = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserLogin"];
    BOOL signedIn = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0;
    NSString *profileTitle = signedIn ? (login.length > 0 ? [NSString stringWithFormat:@"@%@", login] : @"Аккаунт Twitch подключён") : @"Гостевой режим";
    NSString *profileDetail = signedIn ? @"Авторизация выполнена через официальный Twitch OAuth." : @"Подключи аккаунт, чтобы открыть личные подписки и профиль.";
    [self.contentStack addArrangedSubview:[self cardWithTitle:profileTitle detail:profileDetail]];
    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:(signedIn ? @"Выйти из Twitch" : @"Подключить Twitch") action:(signedIn ? @selector(signOutFromTwitch) : @selector(showOAuthNotice))]];
}

- (void)buildSettingsScreen {
    [self addHeader:@"Настройки" subtitle:@"Управляй качеством и расходом ресурсов."];
    [self addSettingRow:@"Чат трансляций" detail:@"Выключен по умолчанию, чтобы экономить память." key:@"TWINChatEnabled" defaultValue:NO];
    [self addSettingRow:@"Автоматическое качество" detail:@"Выбор доступного качества будет учитывать соединение." key:@"TWINAutoQuality" defaultValue:YES];
    [self addSettingRow:@"Экономия памяти" detail:@"Минимизирует фоновые задачи и лишние обновления." key:@"TWINMemorySaver" defaultValue:YES];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Версия 0.1.0"
                                                       detail:@"Ранняя сборка интерфейса. Авторизация и воспроизведение реальных трансляций ещё не подключены."]];
}

- (void)addSettingRow:(NSString *)title detail:(NSString *)detail key:(NSString *)key defaultValue:(BOOL)defaultValue {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.backgroundColor = TWINColorSurface();
    row.layer.cornerRadius = 14.0;

    UILabel *titleLabel = [self labelWithText:title size:15.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detailLabel = [self labelWithText:detail size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, detailLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 5.0;

    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.onTintColor = TWINColorPurple();
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    toggle.on = [defaults objectForKey:key] ? [defaults boolForKey:key] : defaultValue;
    toggle.accessibilityLabel = title;
    NSArray<NSString *> *keys = @[@"TWINChatEnabled", @"TWINAutoQuality", @"TWINMemorySaver"];
    toggle.tag = (NSInteger)[keys indexOfObject:key] + 1;
    [toggle addTarget:self action:@selector(settingChanged:) forControlEvents:UIControlEventValueChanged];

    [row addSubview:labels];
    [row addSubview:toggle];
    toggle.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [labels.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14.0],
        [labels.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [labels.trailingAnchor constraintLessThanOrEqualToAnchor:toggle.leadingAnchor constant:-10.0],
        [toggle.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
        [toggle.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:76.0]
    ]];
    [self.contentStack addArrangedSubview:row];
}

- (void)settingChanged:(UISwitch *)sender {
    NSArray<NSString *> *keys = @[@"TWINChatEnabled", @"TWINAutoQuality", @"TWINMemorySaver"];
    NSInteger index = sender.tag - 1;
    if (index >= 0 && index < (NSInteger)keys.count) {
        [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:keys[(NSUInteger)index]];
    }
}

- (void)openPlayerPreview {
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = @"Предпросмотр TWIN";
    [self.navigationController pushViewController:player animated:YES];
}



- (UIView *)streamButtonForItem:(NSDictionary *)item {
    NSString *name = item[@"user_name"] ?: item[@"user_login"] ?: @"Twitch канал";
    NSString *title = item[@"title"] ?: @"Прямой эфир";
    NSString *game = item[@"game_name"] ?: @"Категория не указана";
    NSNumber *viewers = [item[@"viewer_count"] isKindOfClass:[NSNumber class]] ? item[@"viewer_count"] : @0;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = TWINColorSurface();
    button.layer.cornerRadius = 15.0;
    button.contentEdgeInsets = UIEdgeInsetsMake(15.0, 15.0, 15.0, 15.0);
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    button.titleLabel.numberOfLines = 0;
    button.titleLabel.textAlignment = NSTextAlignmentLeft;
    button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    button.titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
    NSString *text = [NSString stringWithFormat:@"●  LIVE  %@\n%@ · %@ зрителей\n%@", name, game, viewers, title];
    [button setTitle:text forState:UIControlStateNormal];
    [button setTitleColor:TWINColorTextPrimary() forState:UIControlStateNormal];
    button.tag = (NSInteger)self.streamItems.count;
    [self.streamItems addObject:item];
    [button addTarget:self action:@selector(openSelectedStream:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)removeLiveStreamViews {
    for (UIView *view in self.liveStreamViews) {
        [self.contentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.liveStreamViews removeAllObjects];
    [self.streamItems removeAllObjects];
}

- (void)loadTopStreams {
    if ([[TWINOAuthManager sharedManager] storedAccessToken].length == 0) {
        return;
    }
    if (!self.liveStreamViews) {
        self.liveStreamViews = [NSMutableArray array];
    }
    if (!self.streamItems) {
        self.streamItems = [NSMutableArray array];
    }
    [self removeLiveStreamViews];

    [[TWINTwitchAPIClient sharedClient] getTopStreamsWithCompletion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        if (error) {
            UIView *card = [self cardWithTitle:@"Не удалось загрузить эфиры" detail:error.localizedDescription];
            [self.contentStack addArrangedSubview:card];
            [self.liveStreamViews addObject:card];
            return;
        }
        if (items.count == 0) {
            UIView *card = [self cardWithTitle:@"Сейчас нет активных эфиров" detail:@"Попробуй обновить список позже."];
            [self.contentStack addArrangedSubview:card];
            [self.liveStreamViews addObject:card];
            return;
        }
        for (NSDictionary *item in items) {
            UIView *button = [self streamButtonForItem:item];
            [self.contentStack addArrangedSubview:button];
            [self.liveStreamViews addObject:button];
        }
    }];
}

- (void)openSelectedStream:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.streamItems.count) {
        return;
    }
    NSDictionary *item = self.streamItems[(NSUInteger)index];
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = item[@"user_name"] ?: @"Twitch";
    player.channelLogin = item[@"user_login"] ?: @"";
    [self.navigationController pushViewController:player animated:YES];
}

- (void)loadFollowedStreams {
    if ([[TWINOAuthManager sharedManager] storedAccessToken].length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Нужен вход в Twitch"
                                                                       message:@"Подключи аккаунт Twitch, чтобы получить список своих подписок."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    [[TWINTwitchAPIClient sharedClient] getFollowedStreamsWithCompletion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        [self removeLiveStreamViews];

        if (error) {
            UIView *errorCard = [self cardWithTitle:@"Не удалось загрузить эфиры" detail:error.localizedDescription];
            [self.contentStack addArrangedSubview:errorCard];
            [self.followedStreamCards addObject:errorCard];
            return;
        }
        if (items.count == 0) {
            UIView *emptyCard = [self cardWithTitle:@"Сейчас никто не в эфире" detail:@"Среди каналов, на которые ты подписан, нет активных трансляций."];
            [self.contentStack addArrangedSubview:emptyCard];
            [self.followedStreamCards addObject:emptyCard];
            return;
        }

        for (NSDictionary *item in items) {
            UIView *button = [self streamButtonForItem:item];
            [self.contentStack addArrangedSubview:button];
            [self.followedStreamCards addObject:button];
        }
    }];
}

- (void)signOutFromTwitch {
    [[TWINOAuthManager sharedManager] signOut];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Выход выполнен"
                                                                   message:@"Токены Twitch удалены из защищённого хранилища этого устройства."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        for (UIView *view in self.contentStack.arrangedSubviews.copy) {
            [self.contentStack removeArrangedSubview:view];
            [view removeFromSuperview];
        }
        [self buildProfileScreen];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showOAuthNotice {
    [[TWINOAuthManager sharedManager] authorizeFromViewController:self completion:^(BOOL success, NSError * _Nullable error) {
        NSString *title = success ? @"Twitch подключён" : @"Не удалось войти";
        NSString *message = success ? @"Авторизация завершена. Токены сохранены в Keychain." : (error.localizedDescription ?: @"Авторизация отменена.");
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (success) {
                [self rebuildCurrentScreen];
            }
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)rebuildCurrentScreen {
    for (UIView *view in self.contentStack.arrangedSubviews.copy) {
        [self.contentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    self.followedStreamCards = nil;
    self.searchTypeControl = nil;
    [self buildScreenContent];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    NSString *query = [searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (query.length == 0) {
        return;
    }

    TWINAPICompletion completion = ^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        NSString *message = nil;
        if (error) {
            message = error.localizedDescription;
        } else if (items.count == 0) {
            message = self.searchTypeControl.selectedSegmentIndex == 1 ? @"Категории по этому запросу не найдены." : @"Каналы по этому запросу не найдены.";
        } else {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            NSUInteger limit = MIN(items.count, 6);
            for (NSUInteger index = 0; index < limit; index++) {
                NSDictionary *item = items[index];
                NSString *name = self.searchTypeControl.selectedSegmentIndex == 1 ? (item[@"name"] ?: @"Категория") : (item[@"display_name"] ?: item[@"broadcaster_login"] ?: @"Канал");
                NSString *detail = self.searchTypeControl.selectedSegmentIndex == 1 ? @"" : (item[@"title"] ?: @"");
                [lines addObject:detail.length > 0 ? [NSString stringWithFormat:@"%@ — %@", name, detail] : name];
            }
            message = [lines componentsJoinedByString:@"\n"];
        }

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Результаты Twitch" message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    };

    if (self.searchTypeControl.selectedSegmentIndex == 1) {
        [[TWINTwitchAPIClient sharedClient] searchCategoriesWithQuery:query completion:completion];
    } else {
        [[TWINTwitchAPIClient sharedClient] searchChannelsWithQuery:query completion:completion];
    }
}

@end
