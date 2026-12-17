#import "TWINChatManager.h"
#import <CoreFoundation/CoreFoundation.h>

@interface TWINChatManager (StreamCallbacks)
- (void)handleReadStream:(CFReadStreamRef)stream event:(CFStreamEventType)event;
- (void)handleWriteStream:(CFWriteStreamRef)stream event:(CFStreamEventType)event;
@end

static void TWINChatReadCallback(CFReadStreamRef stream, CFStreamEventType event, void *info) {
    TWINChatManager *manager = (__bridge TWINChatManager *)info;
    [manager handleReadStream:stream event:event];
}

static void TWINChatWriteCallback(CFWriteStreamRef stream, CFStreamEventType event, void *info) {
    TWINChatManager *manager = (__bridge TWINChatManager *)info;
    [manager handleWriteStream:stream event:event];
}

@interface TWINChatManager ()
@property (nonatomic) CFReadStreamRef readStream;
@property (nonatomic) CFWriteStreamRef writeStream;
@property (nonatomic, strong) dispatch_queue_t ioQueue;
@property (nonatomic, strong) NSMutableData *inputBuffer;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *outgoingFrames;
@property (nonatomic, assign) NSUInteger queuedWriteBytes;
@property (nonatomic, copy) NSString *channel;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, assign) BOOL readOpened;
@property (nonatomic, assign) BOOL writeOpened;
@property (nonatomic, assign) BOOL authenticated;
@property (nonatomic, assign) BOOL joinedChannel;
@property (nonatomic, assign) NSUInteger pendingMessageAcknowledgements;
@property (nonatomic, assign) BOOL stopping;
@end

@implementation TWINChatManager

- (instancetype)init {
    self = [super init];
    if (self) {
        _ioQueue = dispatch_queue_create("com.rengin.twin.chat-irc", DISPATCH_QUEUE_SERIAL);
        _inputBuffer = [NSMutableData data];
        _outgoingFrames = [NSMutableArray array];
    }
    return self;
}

- (void)startWithChannel:(NSString *)channel username:(NSString *)username accessToken:(NSString *)accessToken {
    NSString *cleanChannel = [[channel ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *cleanUsername = [[username ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    if (cleanChannel.length == 0 || cleanUsername.length == 0 || accessToken.length == 0 ||
        [cleanChannel rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound ||
        [cleanUsername rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        [self notifyStatus:@"Для чата нужен вход Twitch с разрешением chat:read."];
        return;
    }

    dispatch_async(self.ioQueue, ^{
        [self closeStreams];
        self.channel = cleanChannel;
        self.username = cleanUsername;
        self.accessToken = [accessToken copy];
        self.inputBuffer = [NSMutableData data];
        self.outgoingFrames = [NSMutableArray array];
        self.queuedWriteBytes = 0;
        self.readOpened = NO;
        self.writeOpened = NO;
        self.authenticated = NO;
        self.joinedChannel = NO;
        self.pendingMessageAcknowledgements = 0;
        self.stopping = NO;

        CFReadStreamRef readStream = NULL;
        CFWriteStreamRef writeStream = NULL;
        CFStreamCreatePairWithSocketToHost(kCFAllocatorDefault, CFSTR("irc.chat.twitch.tv"), 6697, &readStream, &writeStream);
        if (!readStream || !writeStream) {
            if (readStream) CFRelease(readStream);
            if (writeStream) CFRelease(writeStream);
            [self notifyStatus:@"Не удалось создать защищённое соединение с чатом."];
            return;
        }

        self.readStream = readStream;
        self.writeStream = writeStream;
        NSDictionary *sslSettings = @{
            (__bridge NSString *)kCFStreamSSLPeerName: @"irc.chat.twitch.tv",
            (__bridge NSString *)kCFStreamSSLValidatesCertificateChain: @YES
        };
        CFReadStreamSetProperty(self.readStream, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)sslSettings);
        CFWriteStreamSetProperty(self.writeStream, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)sslSettings);

        CFStreamEventType events = kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable | kCFStreamEventErrorOccurred | kCFStreamEventEndEncountered;
        CFStreamClientContext streamContext = {0, (__bridge void *)self, NULL, NULL, NULL};
        CFReadStreamSetClient(self.readStream, events, TWINChatReadCallback, &streamContext);
        CFWriteStreamSetClient(self.writeStream, kCFStreamEventOpenCompleted | kCFStreamEventCanAcceptBytes | kCFStreamEventErrorOccurred | kCFStreamEventEndEncountered, TWINChatWriteCallback, &streamContext);
        CFReadStreamSetDispatchQueue(self.readStream, self.ioQueue);
        CFWriteStreamSetDispatchQueue(self.writeStream, self.ioQueue);
        CFReadStreamOpen(self.readStream);
        CFWriteStreamOpen(self.writeStream);
        [self notifyStatus:@"Подключение к чату Twitch…"];
    });
}

- (void)handleReadStream:(CFReadStreamRef)stream event:(CFStreamEventType)event {
    if (stream != self.readStream) return;
    if (event == kCFStreamEventOpenCompleted) {
        self.readOpened = YES;
        [self authenticateIfReady];
    } else if (event == kCFStreamEventHasBytesAvailable) {
        uint8_t bytes[2048];
        while (CFReadStreamHasBytesAvailable(self.readStream)) {
            CFIndex count = CFReadStreamRead(self.readStream, bytes, sizeof(bytes));
            if (count > 0) {
                [self.inputBuffer appendBytes:bytes length:(NSUInteger)count];
                if (self.inputBuffer.length > 65536) {
                    [self closeStreams];
                    [self notifyStatus:@"Чат прислал слишком большой пакет. Соединение остановлено."];
                    return;
                }
                [self processBufferedLines];
            } else if (count < 0) {
                [self failWithMessage:@"Ошибка чтения защищённого соединения чата."];
                return;
            } else {
                break;
            }
        }
    } else if (event == kCFStreamEventErrorOccurred || event == kCFStreamEventEndEncountered) {
        [self failWithMessage:@"Соединение с чатом Twitch закрыто."];
    }
}

- (void)handleWriteStream:(CFWriteStreamRef)stream event:(CFStreamEventType)event {
    if (stream != self.writeStream) return;
    if (event == kCFStreamEventOpenCompleted) {
        self.writeOpened = YES;
        [self authenticateIfReady];
        [self flushOutgoingFrames];
    } else if (event == kCFStreamEventCanAcceptBytes) {
        [self flushOutgoingFrames];
    } else if (event == kCFStreamEventErrorOccurred || event == kCFStreamEventEndEncountered) {
        [self failWithMessage:@"Не удалось отправить данные в чат Twitch."];
    }
}

- (void)authenticateIfReady {
    if (!self.readOpened || !self.writeOpened || self.authenticated) return;
    self.authenticated = YES;
    [self sendLine:[NSString stringWithFormat:@"PASS oauth:%@", self.accessToken]];
    [self sendLine:[NSString stringWithFormat:@"NICK %@", self.username]];
    [self sendLine:@"CAP REQ :twitch.tv/tags twitch.tv/commands"];
}

- (void)processBufferedLines {
    const uint8_t *bytes = self.inputBuffer.bytes;
    NSUInteger length = self.inputBuffer.length;
    NSUInteger consumed = 0;
    for (NSUInteger index = 0; index + 1 < length; index++) {
        if (bytes[index] == '\r' && bytes[index + 1] == '\n') {
            NSData *lineData = [self.inputBuffer subdataWithRange:NSMakeRange(consumed, index - consumed)];
            NSString *line = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
            if (line.length > 0) [self processLine:line];
            consumed = index + 2;
            index += 1;
        }
    }
    if (consumed > 0) {
        [self.inputBuffer replaceBytesInRange:NSMakeRange(0, consumed) withBytes:NULL length:0];
    }
}

- (void)processLine:(NSString *)line {
    if ([line hasPrefix:@"PING "]) {
        [self sendLine:[line stringByReplacingOccurrencesOfString:@"PING" withString:@"PONG" options:0 range:NSMakeRange(0, 4)]];
        return;
    }
    if ([line hasPrefix:@"RECONNECT"] || [line hasPrefix:@"ERROR "]) {
        [self failWithMessage:@"Twitch завершил соединение с чатом. Закрой и открой чат, чтобы подключиться снова."];
        return;
    }
    if ([line containsString:@" 001 "]) {
        [self sendLine:[NSString stringWithFormat:@"JOIN #%@", self.channel]];
        [self notifyStatus:[NSString stringWithFormat:@"Подключение к каналу %@…", self.channel]];
        return;
    }
    if ([line containsString:@" ROOMSTATE #"] || [line containsString:@" 366 "]) {
        self.joinedChannel = YES;
        [self notifyStatus:[NSString stringWithFormat:@"Чат подключён: %@", self.channel]];
        return;
    }
    if ([line containsString:@" USERSTATE #"] && self.pendingMessageAcknowledgements > 0) {
        self.pendingMessageAcknowledgements--;
        [self notifyStatus:@"Twitch подтвердил отправку сообщения."];
        return;
    }
    if ([line containsString:@" NOTICE "]) {
        NSString *messageID = nil;
        if ([line hasPrefix:@"@"]) {
            NSRange tagEnd = [line rangeOfString:@" "];
            if (tagEnd.location != NSNotFound && tagEnd.location > 1) {
                NSString *tagText = [line substringWithRange:NSMakeRange(1, tagEnd.location - 1)];
                for (NSString *entry in [tagText componentsSeparatedByString:@";"]) {
                    if ([entry hasPrefix:@"msg-id="]) { messageID = [entry substringFromIndex:7]; break; }
                }
            }
        }
        NSDictionary<NSString *, NSString *> *noticeMessages = @{
            @"login_authentication_failed": @"Twitch отклонил вход. Переподключи аккаунт.",
            @"msg_banned": @"Отправка недоступна: канал заблокировал этот аккаунт.",
            @"msg_channel_suspended": @"Чат этого канала временно недоступен.",
            @"msg_duplicate": @"Это сообщение уже отправлялось. Измени текст и попробуй снова.",
            @"msg_emoteonly": @"В этом канале разрешены только смайлики Twitch.",
            @"msg_followersonly": @"Писать могут только подписчики канала.",
            @"msg_followersonly_zero": @"Писать могут только подписчики канала.",
            @"msg_ratelimit": @"Слишком часто. Подожди немного перед следующей отправкой.",
            @"msg_rejected": @"Twitch отклонил сообщение. Проверь правила и ограничения чата.",
            @"msg_requires_verified_phone_number": @"Twitch требует подтверждённый номер телефона для отправки сообщений.",
            @"msg_slowmode": @"Включён медленный режим. Подожди перед следующей отправкой.",
            @"msg_subsonly": @"Писать могут только платные подписчики канала.",
            @"msg_timedout": @"Отправка недоступна: для аккаунта действует тайм-аут.",
            @"msg_verified_email": @"Twitch требует подтверждённую почту для отправки сообщений."
        };
        NSString *status = noticeMessages[messageID];
        if (status && self.pendingMessageAcknowledgements > 0) self.pendingMessageAcknowledgements--;
        if (!status) {
            NSRange messageRange = [line rangeOfString:@" :" options:NSBackwardsSearch];
            if (messageRange.location != NSNotFound && NSMaxRange(messageRange) < line.length)
                status = [line substringFromIndex:NSMaxRange(messageRange)];
        }
        if (status.length > 0) [self notifyStatus:status];
        return;
    }

    NSRange commandRange = [line rangeOfString:@" PRIVMSG #"];
    if (commandRange.location == NSNotFound) return;

    NSMutableDictionary<NSString *, NSString *> *tags = [NSMutableDictionary dictionary];
    if ([line hasPrefix:@"@"]) {
        NSRange tagEnd = [line rangeOfString:@" "];
        if (tagEnd.location != NSNotFound && tagEnd.location > 1) {
            NSString *tagText = [line substringWithRange:NSMakeRange(1, tagEnd.location - 1)];
            for (NSString *entry in [tagText componentsSeparatedByString:@";"]) {
                NSRange equals = [entry rangeOfString:@"="];
                if (equals.location == NSNotFound) continue;
                NSString *key = [entry substringToIndex:equals.location];
                NSString *value = [entry substringFromIndex:NSMaxRange(equals)];
                value = [[value stringByReplacingOccurrencesOfString:@"\\s" withString:@" "]
                         stringByReplacingOccurrencesOfString:@"\\:" withString:@";"];
                value = [[value stringByReplacingOccurrencesOfString:@"\\r" withString:@"\r"]
                         stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
                value = [value stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
                tags[key] = value;
            }
        }
    }

    NSString *prefix = [line substringToIndex:commandRange.location];
    NSRange taggedPrefix = [prefix rangeOfString:@" :" options:NSBackwardsSearch];
    if (taggedPrefix.location != NSNotFound) prefix = [prefix substringFromIndex:NSMaxRange(taggedPrefix)];
    if ([prefix hasPrefix:@":"]) prefix = [prefix substringFromIndex:1];
    NSRange bang = [prefix rangeOfString:@"!"];
    NSString *sender = bang.location == NSNotFound ? prefix : [prefix substringToIndex:bang.location];
    NSUInteger textStart = NSMaxRange(commandRange);
    NSRange separator = [line rangeOfString:@" :" options:0 range:NSMakeRange(textStart, line.length - textStart)];
    if (separator.location == NSNotFound || NSMaxRange(separator) > line.length) return;
    NSString *message = [line substringFromIndex:NSMaxRange(separator)];
    if (sender.length == 0 || message.length == 0) return;

    NSString *displayName = tags[@"display-name"];
    if (displayName.length == 0) displayName = sender;
    NSString *color = tags[@"color"];
    if (color.length != 7 || ![color hasPrefix:@"#"]) color = nil;
    else {
        NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF#"];
        if ([color rangeOfCharacterFromSet:[hex invertedSet]].location != NSNotFound) color = nil;
    }
    NSMutableArray<NSString *> *badges = [NSMutableArray array];
    for (NSString *badgeEntry in [tags[@"badges"] componentsSeparatedByString:@","]) {
        NSString *badgeName = [[badgeEntry componentsSeparatedByString:@"/"] firstObject];
        if (badgeName.length > 0) [badges addObject:badgeName];
    }

    id<TWINChatManagerDelegate> delegate = self.delegate;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate chatManager:self didReceiveMessageFromUser:sender displayName:displayName color:color badges:badges text:message];
    });
}

- (BOOL)sendLine:(NSString *)line {
    return [self enqueueLine:line completion:nil];
}

- (BOOL)enqueueLine:(NSString *)line completion:(void (^)(BOOL success))completion {
    if (!self.writeStream || line.length == 0 || [line containsString:@"\r"] || [line containsString:@"\n"]) return NO;
    NSData *data = [[line stringByAppendingString:@"\r\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length == 0 || self.queuedWriteBytes + data.length > 65536) return NO;

    NSMutableDictionary *frame = [@{@"data":data, @"offset":@0} mutableCopy];
    if (completion) frame[@"completion"] = [completion copy];
    [self.outgoingFrames addObject:frame];
    self.queuedWriteBytes += data.length;
    [self flushOutgoingFrames];
    return YES;
}

- (void)flushOutgoingFrames {
    while (self.writeStream && self.outgoingFrames.count > 0 && CFWriteStreamCanAcceptBytes(self.writeStream)) {
        NSMutableDictionary *frame = self.outgoingFrames.firstObject;
        NSData *data = frame[@"data"];
        NSUInteger offset = [frame[@"offset"] unsignedIntegerValue];
        if (offset >= data.length) {
            [self.outgoingFrames removeObjectAtIndex:0];
            continue;
        }
        CFIndex written = CFWriteStreamWrite(self.writeStream, (const uint8_t *)data.bytes + offset, (CFIndex)(data.length - offset));
        if (written < 0) {
            [self failWithMessage:@"Ошибка записи в защищённое соединение чата."];
            return;
        }
        if (written == 0) return;

        offset += (NSUInteger)written;
        self.queuedWriteBytes = self.queuedWriteBytes >= (NSUInteger)written ? self.queuedWriteBytes - (NSUInteger)written : 0;
        frame[@"offset"] = @(offset);
        if (offset >= data.length) {
            void (^completion)(BOOL) = frame[@"completion"];
            [self.outgoingFrames removeObjectAtIndex:0];
            if (completion) completion(YES);
        }
    }
}

- (void)failPendingOutgoingFrames {
    NSArray<NSDictionary *> *frames = [self.outgoingFrames copy];
    [self.outgoingFrames removeAllObjects];
    self.queuedWriteBytes = 0;
    for (NSDictionary *frame in frames) {
        void (^completion)(BOOL) = frame[@"completion"];
        if (completion) completion(NO);
    }
}

- (void)notifyStatus:(NSString *)status {
    id<TWINChatManagerDelegate> delegate = self.delegate;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate chatManager:self didUpdateStatus:status];
    });
}

- (void)failWithMessage:(NSString *)message {
    [self closeStreams];
    [self notifyStatus:message];
}


- (void)sendMessage:(NSString *)message completion:(void (^)(NSError * _Nullable error))completion {
    NSString *cleanMessage = [message stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *lineBreaks = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    if (cleanMessage.length == 0 || cleanMessage.length > 500 || [cleanMessage rangeOfCharacterFromSet:lineBreaks].location != NSNotFound) {
        NSError *validationError = [NSError errorWithDomain:@"TWIN.Chat" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Сообщение должно содержать от 1 до 500 символов без переносов строк."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(validationError); });
        return;
    }
    dispatch_async(self.ioQueue, ^{
        if (!self.authenticated || !self.joinedChannel || !self.writeStream || !CFWriteStreamCanAcceptBytes(self.writeStream)) {
            NSError *stateError = [NSError errorWithDomain:@"TWIN.Chat" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Чат ещё не подключён. Дождись подключения и попробуй снова."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(stateError); });
            return;
        }
        BOOL queued = [self enqueueLine:[NSString stringWithFormat:@"PRIVMSG #%@ :%@", self.channel, cleanMessage] completion:^(BOOL success) {
            if (!success) {
                NSError *writeError = [NSError errorWithDomain:@"TWIN.Chat" code:3 userInfo:@{NSLocalizedDescriptionKey:@"Не удалось передать сообщение в Twitch. Текст сохранён — попробуй отправить ещё раз."}];
                if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(writeError); });
                return;
            }
            self.pendingMessageAcknowledgements++;
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }];
        if (!queued) {
            NSError *queueError = [NSError errorWithDomain:@"TWIN.Chat" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Очередь отправки чата переполнена или соединение недоступно. Попробуй позже."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(queueError); });
        }
    });
}

- (void)stop {
    dispatch_async(self.ioQueue, ^{
        self.stopping = YES;
        [self closeStreams];
        self.accessToken = nil;
        self.channel = nil;
        self.username = nil;
        self.inputBuffer = [NSMutableData data];
        [self notifyStatus:@"Чат остановлен."];
    });
}

- (void)closeStreams {
    if (self.readStream) {
        CFReadStreamSetClient(self.readStream, 0, NULL, NULL);
        CFReadStreamSetDispatchQueue(self.readStream, NULL);
        CFReadStreamClose(self.readStream);
        CFRelease(self.readStream);
        self.readStream = NULL;
    }
    if (self.writeStream) {
        CFWriteStreamSetClient(self.writeStream, 0, NULL, NULL);
        CFWriteStreamSetDispatchQueue(self.writeStream, NULL);
        CFWriteStreamClose(self.writeStream);
        CFRelease(self.writeStream);
        self.writeStream = NULL;
    }
    self.readOpened = NO;
    self.writeOpened = NO;
    self.authenticated = NO;
    self.joinedChannel = NO;
    self.pendingMessageAcknowledgements = 0;
    [self failPendingOutgoingFrames];
}

@end
