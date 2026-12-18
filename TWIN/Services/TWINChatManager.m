#import "TWINChatManager.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>

static NSString * const TWINChatSendHistoryKey = @"TWINChatSendHistory";

static void TWINRecordChatError(NSString *code, NSString *message) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *history = [[defaults arrayForKey:@"TWINErrorHistory"] mutableCopy] ?: [NSMutableArray array];
    [history insertObject:@{@"code": code ?: @"TWIN-C000",
                            @"message": message ?: @"",
                            @"date": @([[NSDate date] timeIntervalSince1970])} atIndex:0];
    if (history.count > 100) [history removeObjectsInRange:NSMakeRange(100, history.count - 100)];
    [defaults setObject:history forKey:@"TWINErrorHistory"];
}

@interface TWINChatManager (StreamCallbacks)
- (void)handleReadStream:(CFReadStreamRef)stream event:(CFStreamEventType)event;
- (void)handleWriteStream:(CFWriteStreamRef)stream event:(CFStreamEventType)event;
@end

// CFStream callbacks may already be queued when the chat screen starts tearing down.
 // Retain the Objective-C manager for as long as either stream owns this context;
 // closeStreams removes both clients and releases their context references.
static void *TWINChatStreamContextRetain(void *info) {
    id object = (__bridge id)info;
    return (__bridge_retained void *)object;
}

static void TWINChatStreamContextRelease(void *info) {
    id object = (__bridge_transfer id)info;
    (void)object;
}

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
@property (nonatomic, strong) NSMutableArray<NSDictionary<NSString *, id> *> *pendingOutgoingChatEchoes;
@property (nonatomic, assign) NSUInteger queuedWriteBytes;
@property (nonatomic, copy) NSString *channel;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, assign) BOOL readOpened;
@property (nonatomic, assign) BOOL writeOpened;
@property (nonatomic, assign) BOOL authenticated;
@property (nonatomic, assign) BOOL joinedChannel;
@property (nonatomic, assign) NSUInteger pendingMessageAcknowledgements;
@property (nonatomic, assign) BOOL receivedInitialUserState;
@property (nonatomic, assign) BOOL receivedInitialRoomState;
@property (nonatomic, assign) NSTimeInterval channelSlowModeSeconds;
@property (nonatomic, assign) BOOL serverReconnectScheduled;
@property (nonatomic, assign) BOOL stopping;
@property (atomic, assign) NSUInteger connectionGeneration;
@property (nonatomic, assign) NSUInteger streamGeneration;
- (void)reconnectAfterServerRequest;
- (void)scheduleConnectionTimeoutForGeneration:(NSUInteger)generation;
- (NSString *)ircCommandFromLine:(NSString *)line;
- (BOOL)sendLine:(NSString *)line;
- (BOOL)enqueueLine:(NSString *)line completion:(nullable void (^)(BOOL success))completion;
- (void)flushOutgoingFrames;
- (void)failPendingOutgoingFrames;
- (NSError *)reserveChatSendForChannel:(NSString *)channel username:(NSString *)username timestamp:(NSTimeInterval)timestamp;
- (void)removeChatSendReservationForChannel:(NSString *)channel username:(NSString *)username timestamp:(NSTimeInterval)timestamp;
@end

@implementation TWINChatManager

- (instancetype)init {
    self = [super init];
    if (self) {
        _ioQueue = dispatch_queue_create("com.rengin.twin.chat-irc", DISPATCH_QUEUE_SERIAL);
        _inputBuffer = [NSMutableData data];
        _outgoingFrames = [NSMutableArray array];
        _pendingOutgoingChatEchoes = [NSMutableArray array];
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
        TWINRecordChatError(@"TWIN-C002", @"Для чата нужны корректный канал, имя аккаунта, access token и разрешение chat:read.");
        [self notifyStatus:@"Для чата нужен вход Twitch с разрешением chat:read."];
        return;
    }

    NSUInteger connectionGeneration = 0;
    @synchronized (self) {
        self.connectionGeneration += 1;
        connectionGeneration = self.connectionGeneration;
    }
    dispatch_async(self.ioQueue, ^{
        // A later start/stop request supersedes this queued connection attempt.
        if (self.connectionGeneration != connectionGeneration) return;
        [self closeStreams];
        self.streamGeneration = connectionGeneration;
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
        [self.pendingOutgoingChatEchoes removeAllObjects];
        self.receivedInitialUserState = NO;
        self.receivedInitialRoomState = NO;
        self.channelSlowModeSeconds = 0.0;
        self.serverReconnectScheduled = NO;
        self.stopping = NO;

        CFReadStreamRef readStream = NULL;
        CFWriteStreamRef writeStream = NULL;
        CFStreamCreatePairWithSocketToHost(kCFAllocatorDefault, CFSTR("irc.chat.twitch.tv"), 6697, &readStream, &writeStream);
        if (!readStream || !writeStream) {
            if (readStream) CFRelease(readStream);
            if (writeStream) CFRelease(writeStream);
            self.streamGeneration = 0;
            [self notifyStatus:@"Не удалось создать защищённое соединение с чатом."];
            return;
        }

        self.readStream = readStream;
        self.writeStream = writeStream;
        NSDictionary *sslSettings = @{
            (__bridge NSString *)kCFStreamSSLPeerName: @"irc.chat.twitch.tv",
            (__bridge NSString *)kCFStreamSSLValidatesCertificateChain: @YES
        };
        BOOL readTLSConfigured = CFReadStreamSetProperty(self.readStream, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)sslSettings);
        BOOL writeTLSConfigured = CFWriteStreamSetProperty(self.writeStream, kCFStreamPropertySSLSettings, (__bridge CFTypeRef)sslSettings);
        if (!readTLSConfigured || !writeTLSConfigured) {
            [self closeStreams];
            [self notifyStatus:@"Не удалось проверить TLS-сертификат чата Twitch. Соединение закрыто."];
            return;
        }

        CFStreamEventType events = kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable | kCFStreamEventErrorOccurred | kCFStreamEventEndEncountered;
        CFStreamClientContext streamContext = {0, (__bridge void *)self, TWINChatStreamContextRetain, TWINChatStreamContextRelease, NULL};
        BOOL readClientConfigured = CFReadStreamSetClient(self.readStream, events, TWINChatReadCallback, &streamContext);
        BOOL writeClientConfigured = CFWriteStreamSetClient(self.writeStream, kCFStreamEventOpenCompleted | kCFStreamEventCanAcceptBytes | kCFStreamEventErrorOccurred | kCFStreamEventEndEncountered, TWINChatWriteCallback, &streamContext);
        CFReadStreamSetDispatchQueue(self.readStream, self.ioQueue);
        CFWriteStreamSetDispatchQueue(self.writeStream, self.ioQueue);
        if (!readClientConfigured || !writeClientConfigured) {
            [self closeStreams];
            [self notifyStatus:@"Не удалось настроить защищённое соединение с чатом Twitch."];
            return;
        }

        BOOL didOpenReadStream = CFReadStreamOpen(self.readStream);
        BOOL didOpenWriteStream = CFWriteStreamOpen(self.writeStream);
        if (!didOpenReadStream || !didOpenWriteStream) {
            [self closeStreams];
            [self notifyStatus:@"Не удалось открыть защищённое соединение с чатом Twitch."];
            return;
        }
        [self notifyStatus:@"Подключение к чату Twitch…"];
        [self scheduleConnectionTimeoutForGeneration:connectionGeneration];
    });
}

- (void)scheduleConnectionTimeoutForGeneration:(NSUInteger)generation {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)), self.ioQueue, ^{
        if (self.connectionGeneration != generation || self.stopping || self.joinedChannel ||
            (!self.readStream && !self.writeStream)) return;
        [self failWithMessage:@"Twitch не ответил за 20 секунд. Проверь интернет и нажми «Переподключить»."];
    });
}

- (void)handleReadStream:(CFReadStreamRef)stream event:(CFStreamEventType)event {
    if (stream != self.readStream || self.streamGeneration != self.connectionGeneration) return;
    if (event == kCFStreamEventOpenCompleted) {
        self.readOpened = YES;
        [self authenticateIfReady];
    } else if (event == kCFStreamEventHasBytesAvailable) {
        uint8_t bytes[2048];
        while (self.streamGeneration == self.connectionGeneration &&
               CFReadStreamHasBytesAvailable(self.readStream)) {
            CFIndex count = CFReadStreamRead(self.readStream, bytes, sizeof(bytes));
            if (count > 0) {
                [self.inputBuffer appendBytes:bytes length:(NSUInteger)count];
                if (self.inputBuffer.length > 65536) {
                    [self closeStreams];
                    [self notifyStatus:@"Чат прислал слишком большой пакет. Соединение остановлено."];
                    return;
                }
                [self processBufferedLines];
                // Processing a complete IRC frame can close or replace this stream.
                // Do not query the old stream again after that transition.
                if (stream != self.readStream || self.streamGeneration != self.connectionGeneration) return;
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
    if (stream != self.writeStream || self.streamGeneration != self.connectionGeneration) return;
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
    CFReadStreamRef sourceStream = self.readStream;
    NSUInteger sourceGeneration = self.streamGeneration;
    if (!sourceStream || sourceGeneration == 0 || sourceGeneration != self.connectionGeneration) return;
    CFRetain(sourceStream);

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

            // ERROR/RECONNECT can close this stream. Discard the rest of the
            // old packet instead of delivering its trailing messages.
            if (sourceStream != self.readStream || sourceGeneration != self.connectionGeneration ||
                sourceGeneration != self.streamGeneration) {
                consumed = length;
                break;
            }
        }
    }
    if (consumed > 0) {
        [self.inputBuffer replaceBytesInRange:NSMakeRange(0, consumed) withBytes:NULL length:0];
    }
    CFRelease(sourceStream);
}

- (NSString *)ircCommandFromLine:(NSString *)line {
    if (line.length == 0) return @"";

    NSString *remaining = line;
    if ([remaining hasPrefix:@"@"]) {
        NSRange separator = [remaining rangeOfString:@" "];
        if (separator.location == NSNotFound) return @"";
        remaining = [remaining substringFromIndex:NSMaxRange(separator)];
    }
    if ([remaining hasPrefix:@":"]) {
        NSRange separator = [remaining rangeOfString:@" "];
        if (separator.location == NSNotFound) return @"";
        remaining = [remaining substringFromIndex:NSMaxRange(separator)];
    }

    NSRange commandEnd = [remaining rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *command = commandEnd.location == NSNotFound ? remaining : [remaining substringToIndex:commandEnd.location];
    return command.uppercaseString;
}

- (BOOL)consumePendingOutgoingEchoFromSender:(NSString *)sender message:(NSString *)message {
    if (sender.length == 0 || self.username.length == 0 ||
        [sender caseInsensitiveCompare:self.username] != NSOrderedSame) {
        return NO;
    }

    // Twitch echoes messages sent by the active account back over IRC. TWIN
    // already adds a local echo after the complete IRC line is written, so
    // consume only an exact, recent self-echo instead of duplicating it.
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSInteger index = (NSInteger)self.pendingOutgoingChatEchoes.count - 1; index >= 0; index--) {
        NSDictionary<NSString *, id> *pending = self.pendingOutgoingChatEchoes[(NSUInteger)index];
        NSTimeInterval timestamp = [pending[@"timestamp"] doubleValue];
        if (now - timestamp > 10.0 || timestamp > now + 2.0) {
            [self.pendingOutgoingChatEchoes removeObjectAtIndex:(NSUInteger)index];
        }
    }

    for (NSUInteger index = 0; index < self.pendingOutgoingChatEchoes.count; index++) {
        NSDictionary<NSString *, id> *pending = self.pendingOutgoingChatEchoes[index];
        if ([pending[@"message"] isEqualToString:message]) {
            [self.pendingOutgoingChatEchoes removeObjectAtIndex:index];
            return YES;
        }
    }
    return NO;
}

- (void)processLine:(NSString *)line {
    if ([line hasPrefix:@"PING "]) {
        [self sendLine:[line stringByReplacingOccurrencesOfString:@"PING" withString:@"PONG" options:0 range:NSMakeRange(0, 4)]];
        return;
    }
    NSString *ircCommand = [self ircCommandFromLine:line];
    if ([ircCommand isEqualToString:@"RECONNECT"]) {
        [self reconnectAfterServerRequest];
        return;
    }
    if ([ircCommand isEqualToString:@"ERROR"]) {
        [self failWithMessage:@"Twitch завершил соединение с чатом. Нажми «Переподключить», чтобы попробовать снова."];
        return;
    }
    if ([line containsString:@" 001 "]) {
        [self sendLine:[NSString stringWithFormat:@"JOIN #%@", self.channel]];
        [self notifyStatus:[NSString stringWithFormat:@"Подключение к каналу %@…", self.channel]];
        return;
    }
    if ([line containsString:@" ROOMSTATE #"]) {
        self.receivedInitialRoomState = YES;
        // Twitch includes the channel's slow-mode interval as a ROOMSTATE tag.
        // Keep the last known value when a partial ROOMSTATE update omits it.
        if ([line hasPrefix:@"@"]) {
            NSRange tagEnd = [line rangeOfString:@" "];
            if (tagEnd.location != NSNotFound && tagEnd.location > 1) {
                NSString *tagText = [line substringWithRange:NSMakeRange(1, tagEnd.location - 1)];
                for (NSString *entry in [tagText componentsSeparatedByString:@";"]) {
                    if ([entry hasPrefix:@"slow="]) {
                        NSString *rawValue = [entry substringFromIndex:5];
                        NSScanner *scanner = [NSScanner scannerWithString:rawValue];
                        NSInteger seconds = 0;
                        if ([scanner scanInteger:&seconds] && scanner.isAtEnd && seconds >= 0) {
                            self.channelSlowModeSeconds = (NSTimeInterval)seconds;
                        }
                        break;
                    }
                }
            }
        }
        if (self.receivedInitialUserState && !self.joinedChannel) {
            self.joinedChannel = YES;
            [self notifyStatus:[NSString stringWithFormat:@"Чат подключён: %@", self.channel]];
        }
        return;
    }
    if ([line containsString:@" 366 "]) {
        return;
    }
    if ([line containsString:@" USERSTATE #"]) {
        if (!self.receivedInitialUserState) {
            self.receivedInitialUserState = YES;
            if (self.receivedInitialRoomState && !self.joinedChannel) {
                self.joinedChannel = YES;
                [self notifyStatus:[NSString stringWithFormat:@"Чат подключён: %@", self.channel]];
            }
            return;
        }
        if (self.pendingMessageAcknowledgements > 0) {
            self.pendingMessageAcknowledgements--;
            [self notifyStatus:@"Получен ответ Twitch после передачи сообщения."];
        }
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
            @"msg_bad_characters": @"Twitch не принял сообщение из-за неподдерживаемых символов.",
            @"msg_channel_blocked": @"Сообщение отклонено: аккаунт ограничен правилами этого канала.",
            @"msg_channel_suspended": @"Чат этого канала временно недоступен.",
            @"msg_duplicate": @"Это сообщение уже отправлялось. Измени текст и попробуй снова.",
            @"msg_emoteonly": @"В этом канале разрешены только смайлики Twitch.",
            @"msg_followersonly": @"Писать могут только те, кто подписан на канал.",
            @"msg_followersonly_followed": @"В этом канале нужно быть подписанным дольше установленного срока.",
            @"msg_followersonly_zero": @"Писать могут только те, кто подписан на канал.",
            @"msg_r9k": @"В канале включён режим уникальных сообщений. Измени текст.",
            @"msg_ratelimit": @"Слишком часто. Подожди немного перед следующей отправкой.",
            @"msg_rejected": @"Twitch отклонил сообщение. Проверь правила и ограничения чата.",
            @"msg_rejected_mandatory": @"Сообщение не прошло обязательные правила модерации канала.",
            @"msg_requires_verified_phone_number": @"Twitch требует подтверждённый номер телефона для отправки сообщений.",
            @"msg_slowmode": @"Включён медленный режим. Подожди перед следующей отправкой.",
            @"msg_subsonly": @"Писать могут только платные подписчики канала.",
            @"msg_suspended": @"Twitch запретил это действие для аккаунта.",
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

    if ([self consumePendingOutgoingEchoFromSender:sender message:message]) return;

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
    NSUInteger messageGeneration = self.connectionGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!delegate || self.delegate != delegate || self.connectionGeneration != messageGeneration) return;
        [delegate chatManager:self didReceiveMessageFromUser:sender displayName:displayName color:color badges:badges text:message];
    });
}

- (BOOL)sendLine:(NSString *)line {
    return [self enqueueLine:line completion:nil];
}

- (BOOL)enqueueLine:(NSString *)line completion:(void (^)(BOOL success))completion {
    if (!self.writeStream || self.streamGeneration != self.connectionGeneration ||
        line.length == 0 || [line containsString:@"\r"] || [line containsString:@"\n"]) return NO;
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
    while (self.writeStream && self.streamGeneration == self.connectionGeneration &&
           self.outgoingFrames.count > 0 && CFWriteStreamCanAcceptBytes(self.writeStream)) {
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
    NSUInteger statusGeneration = self.connectionGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!delegate || self.delegate != delegate || self.connectionGeneration != statusGeneration) return;
        [delegate chatManager:self didUpdateStatus:status];
    });
}

- (void)failWithMessage:(NSString *)message {
    TWINRecordChatError(@"TWIN-C001", message ?: @"Соединение Twitch IRC завершилось ошибкой.");
    @synchronized (self) {
        self.connectionGeneration += 1;
    }
    [self closeStreams];
    [self notifyStatus:message];
}

- (void)reconnectAfterServerRequest {
    if (self.stopping || self.serverReconnectScheduled) return;

    NSString *channel = [self.channel copy];
    NSString *username = [self.username copy];
    NSString *accessToken = [self.accessToken copy];
    if (channel.length == 0 || username.length == 0 || accessToken.length == 0) {
        [self failWithMessage:@"Twitch попросил переподключиться, но данные сессии недоступны. Открой чат заново."];
        return;
    }

    self.serverReconnectScheduled = YES;
    @synchronized (self) {
        self.connectionGeneration += 1;
    }
    [self closeStreams];
    [self notifyStatus:@"Twitch обновляет соединение. TWIN автоматически подключится снова…"];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), self.ioQueue, ^{
        if (self.stopping || !self.serverReconnectScheduled) return;
        [self startWithChannel:channel username:username accessToken:accessToken];
    });
}



- (NSError *)reserveChatSendForChannel:(NSString *)channel username:(NSString *)username timestamp:(NSTimeInterval)timestamp {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *stored = [defaults arrayForKey:TWINChatSendHistoryKey] ?: @[];
    NSMutableArray<NSDictionary *> *recent = [NSMutableArray array];
    NSTimeInterval lastForChannel = 0.0;

    for (id item in stored) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *record = (NSDictionary *)item;
        NSNumber *recordTime = [record[@"timestamp"] isKindOfClass:[NSNumber class]] ? record[@"timestamp"] : nil;
        NSString *recordChannel = [record[@"channel"] isKindOfClass:[NSString class]] ? record[@"channel"] : nil;
        NSString *recordUsername = [record[@"username"] isKindOfClass:[NSString class]] ? record[@"username"] : nil;
        if (!recordTime || recordChannel.length == 0 || recordUsername.length == 0) continue;
        NSTimeInterval sentAt = recordTime.doubleValue;
        if (timestamp - sentAt < 0 || timestamp - sentAt >= 30.0) continue;
        [recent addObject:record];
        if ([recordUsername isEqualToString:username] && [recordChannel isEqualToString:channel] && sentAt > lastForChannel) lastForChannel = sentAt;
    }

    NSUInteger accountRecentCount = 0;
    for (NSDictionary *record in recent) {
        if ([record[@"username"] isEqualToString:username]) accountRecentCount++;
    }
    if (accountRecentCount >= 20) {
        [defaults setObject:recent forKey:TWINChatSendHistoryKey];
        return [NSError errorWithDomain:@"TWIN.Chat" code:5 userInfo:@{NSLocalizedDescriptionKey:@"Локальный лимит TWIN: уже отправлено 20 сообщений за последние 30 секунд для этого аккаунта. Подожди немного."}];
    }
    NSTimeInterval elapsed = timestamp - lastForChannel;
    NSTimeInterval requiredDelay = MAX(1.0, self.channelSlowModeSeconds);
    if (lastForChannel > 0.0 && elapsed < requiredDelay) {
        NSTimeInterval remaining = MAX(0.0, requiredDelay - elapsed);
        [defaults setObject:recent forKey:TWINChatSendHistoryKey];
        return [NSError errorWithDomain:@"TWIN.Chat" code:6 userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Подожди %.1f с перед следующим сообщением в этом канале.", remaining]}];
    }

    [recent addObject:@{@"timestamp":@(timestamp), @"channel":channel, @"username":username}];
    [defaults setObject:recent forKey:TWINChatSendHistoryKey];
    return nil;
}

- (void)removeChatSendReservationForChannel:(NSString *)channel username:(NSString *)username timestamp:(NSTimeInterval)timestamp {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *stored = [defaults arrayForKey:TWINChatSendHistoryKey] ?: @[];
    NSMutableArray *updated = [NSMutableArray array];
    BOOL removed = NO;
    for (id item in stored) {
        if (!removed && [item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *record = (NSDictionary *)item;
            NSString *recordChannel = [record[@"channel"] isKindOfClass:[NSString class]] ? record[@"channel"] : nil;
            NSString *recordUsername = [record[@"username"] isKindOfClass:[NSString class]] ? record[@"username"] : nil;
            NSNumber *recordTime = [record[@"timestamp"] isKindOfClass:[NSNumber class]] ? record[@"timestamp"] : nil;
            if ([recordChannel isEqualToString:channel] && [recordUsername isEqualToString:username] && recordTime && fabs(recordTime.doubleValue - timestamp) < 0.0001) {
                removed = YES;
                continue;
            }
        }
        [updated addObject:item];
    }
    [defaults setObject:updated forKey:TWINChatSendHistoryKey];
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
        if (!self.authenticated || !self.joinedChannel || !self.writeStream ||
            self.streamGeneration != self.connectionGeneration) {
            NSError *stateError = [NSError errorWithDomain:@"TWIN.Chat" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Чат ещё не подключён. Дождись подключения и попробуй снова."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(stateError); });
            return;
        }
        NSString *sendingChannel = [self.channel copy];
        NSString *sendingUsername = [self.username copy];
        NSTimeInterval reservationTime = [[NSDate date] timeIntervalSince1970];
        NSError *rateLimitError = [self reserveChatSendForChannel:sendingChannel username:sendingUsername timestamp:reservationTime];
        if (rateLimitError) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(rateLimitError); });
            return;
        }

        BOOL queued = [self enqueueLine:[NSString stringWithFormat:@"PRIVMSG #%@ :%@", sendingChannel, cleanMessage] completion:^(BOOL success) {
            if (!success) {
                [self removeChatSendReservationForChannel:sendingChannel username:sendingUsername timestamp:reservationTime];
                NSError *writeError = [NSError errorWithDomain:@"TWIN.Chat" code:3 userInfo:@{NSLocalizedDescriptionKey:@"Не удалось передать сообщение в Twitch. Текст сохранён — попробуй отправить ещё раз."}];
                if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(writeError); });
                return;
            }
            NSTimeInterval echoTimestamp = [[NSDate date] timeIntervalSince1970];
            [self.pendingOutgoingChatEchoes addObject:@{
                @"message": [cleanMessage copy],
                @"timestamp": @(echoTimestamp)
            }];
            while (self.pendingOutgoingChatEchoes.count > 20) {
                [self.pendingOutgoingChatEchoes removeObjectAtIndex:0];
            }
            self.pendingMessageAcknowledgements++;
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }];
        if (!queued) {
            [self removeChatSendReservationForChannel:sendingChannel username:sendingUsername timestamp:reservationTime];
            NSError *queueError = [NSError errorWithDomain:@"TWIN.Chat" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Очередь отправки чата переполнена или соединение недоступно. Попробуй позже."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(queueError); });
        }
    });
}

- (void)stop {
    NSUInteger stopGeneration = 0;
    @synchronized (self) {
        self.connectionGeneration += 1;
        stopGeneration = self.connectionGeneration;
    }
    dispatch_async(self.ioQueue, ^{
        if (self.connectionGeneration != stopGeneration) return;
        self.stopping = YES;
        self.serverReconnectScheduled = NO;
        [self closeStreams];
        self.accessToken = nil;
        self.channel = nil;
        self.username = nil;
        self.inputBuffer = [NSMutableData data];
        [self notifyStatus:@"Чат остановлен."];
    });
}

- (void)closeStreams {
    self.streamGeneration = 0;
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
    [self.pendingOutgoingChatEchoes removeAllObjects];
    self.receivedInitialUserState = NO;
    self.receivedInitialRoomState = NO;
    self.channelSlowModeSeconds = 0.0;
    [self failPendingOutgoingFrames];
}

@end
