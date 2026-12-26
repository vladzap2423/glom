// Offline TDJSON test double for the macOS smoke test only.
#import <Foundation/Foundation.h>
#include <unistd.h>
void *td_json_client_create(void) {
  @autoreleasepool {
    NSMutableDictionary *d = [@{@"q" : [NSMutableArray array]} mutableCopy];
    NSString *probe = NSProcessInfo.processInfo.environment[@"PV_MAC_PROBE"];
    if (probe.length) {
      BOOL directory = NO;
      if (!probe.isAbsolutePath || ![[NSFileManager defaultManager] fileExistsAtPath:probe isDirectory:&directory] || !directory)
        abort();
      d[@"probe"] = probe;
      d[@"state"] = @{@"@type" : @"authorizationStateWaitTdlibParameters"};
    }
    return (__bridge_retained void *)d;
  }
}
const char *td_json_client_execute(void *c, const char *s) { return NULL; }
void td_json_client_destroy(void *c) {
  @autoreleasepool {
    (void)CFBridgingRelease(c);
  }
}
const char *td_json_client_receive(void *c, double timeout) {
  @autoreleasepool {
    NSMutableDictionary *d = (__bridge id)c;
    @synchronized(d) {
      NSMutableArray *q = d[@"q"];
      if (q.count) {
        d[@"last"] = [q firstObject];
        [q removeObjectAtIndex:0];
        return [d[@"last"] UTF8String];
      }
    }
    usleep(1000);
    return NULL;
  }
}
static void emit(NSMutableDictionary *d, NSDictionary *obj) {
  NSData *bytes = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
  [d[@"q"] addObject:[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]];
}
static BOOL exists(NSString *dir, NSString *name) {
  return [[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:name]];
}
static void mark(NSString *dir, NSString *name, NSNumber *value) {
  if (![value.stringValue writeToFile:[dir stringByAppendingPathComponent:name]
                            atomically:YES encoding:NSUTF8StringEncoding error:nil])
    abort();
}
static void transition(NSMutableDictionary *d, NSDictionary *state) {
  d[@"state"] = state;
  emit(d, @{@"@type" : @"updateAuthorizationState", @"authorization_state" : state});
}
static NSDictionary *probeFile(NSMutableDictionary *d, NSDictionary *r) {
  NSString *dir = d[@"probe"];
  NSString *op = r[@"@type"];
  long long offset = [r[@"offset"] longLongValue], size = [d[@"length"] longLongValue];
  if ([r[@"file_id"] intValue] != 4 || offset < 0 || offset >= size)
    return @{@"@type" : @"error", @"code" : @404, @"message" : @"NOT_FOUND"};
  if ([op isEqual:@"downloadFile"]) {
    if (dir && !exists(dir, @"first-offset"))
      mark(dir, @"first-offset", @(offset));
    if (dir && offset && exists(dir, @"block-second")) {
      mark(dir, @"blocked", @(offset));
      return nil;
    }
    long long limit = [r[@"limit"] longLongValue];
    if (limit < 0) abort();
    long long available = limit ? MIN(limit, size - offset) : size - offset;
    d[@"start"] = @(offset);
    d[@"end"] = @(offset + available);
    return @{
      @"@type" : @"file", @"id" : @4, @"size" : @(size),
      @"remote" : @{@"unique_id" : @"fixture-document"},
      @"local" : @{@"is_downloading_completed" : @(available == size),
                   @"download_offset" : @(offset), @"downloaded_prefix_size" : @(available),
                   @"downloaded_size" : @(available)}
    };
  }
  long long prefix = offset < [d[@"start"] longLongValue] ? 0 : MAX(0LL, [d[@"end"] longLongValue] - offset);
  if ([op isEqual:@"getFileDownloadedPrefixSize"])
    return @{@"@type" : @"fileDownloadedPrefixSize", @"size" : @(prefix)};
  long long count = [r[@"count"] longLongValue];
  if (count <= 0 || count > prefix) abort();
  NSFileHandle *f = [NSFileHandle fileHandleForReadingAtPath:(dir ? [dir stringByAppendingPathComponent:@"remote.bin"] : d[@"file"])];
  [f seekToFileOffset:offset];
  NSData *data = [f readDataOfLength:count];
  [f closeFile];
  if (data.length != count) abort();
  return @{@"@type" : @"data", @"data" : [data base64EncodedStringWithOptions:0]};
}
void td_json_client_send(void *c, const char *s) {
  @autoreleasepool {
    NSMutableDictionary *d = (__bridge id)c;
    NSDictionary *r = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:s length:strlen(s)]
                                                      options:0
                                                        error:nil];
    NSString *op = r[@"@type"];
    @synchronized(d) {
      NSString *dir = d[@"probe"];
      NSString *remote = [dir stringByAppendingPathComponent:@"remote.bin"];
      NSDictionary *reply = @{@"@type" : @"ok"};
      if ([op isEqual:@"close"]) {
        emit(
            d, @{
              @"@type" : @"updateAuthorizationState",
              @"authorization_state" : @{@"@type" : @"authorizationStateClosed"}
            });
        return;
      }
      if ([op isEqual:@"setTdlibParameters"]) {
        d[@"file"] = [r[@"files_directory"] stringByAppendingPathComponent:@"isolated.bin"];
        emit(d, @{@"@type" : @"updateConnectionState", @"state" : @{@"@type" : @"connectionStateReady"}});
      }
      if ([op isEqual:@"getAuthorizationState"])
        reply =
            @{@"@type" : d[@"file"] ? @"authorizationStateReady" : @"authorizationStateWaitTdlibParameters"};
      if (dir) {
        if ([op isEqual:@"setTdlibParameters"]) {
          d[@"length"] = [[NSFileManager defaultManager] attributesOfItemAtPath:remote error:nil][NSFileSize];
          transition(d, @{@"@type" : exists(dir, @"ready") ? @"authorizationStateReady" : @"authorizationStateWaitPhoneNumber"});
        } else if ([op isEqual:@"getAuthorizationState"]) {
          reply = d[@"state"];
        } else if ([op isEqual:@"setAuthenticationPhoneNumber"]) {
          transition(d, @{@"@type" : @"authorizationStateWaitCode"});
        } else if ([op isEqual:@"requestQrCodeAuthentication"]) {
          transition(d, @{@"@type" : @"authorizationStateWaitOtherDeviceConfirmation", @"link" : @"tg://login?token=fixture"});
        } else if ([op isEqual:@"checkAuthenticationCode"]) {
          if ([r[@"code"] isEqual:@"12345"])
            transition(d, @{@"@type" : @"authorizationStateWaitPassword"});
          else
            reply = @{@"@type" : @"error", @"code" : @400, @"message" : @"PHONE_CODE_INVALID"};
        } else if ([op isEqual:@"checkAuthenticationPassword"]) {
          if ([r[@"password"] isEqual:@"fixture"]) {
            mark(dir, @"ready", @1);
            transition(d, @{@"@type" : @"authorizationStateReady"});
          } else {
            reply = @{@"@type" : @"error", @"code" : @400, @"message" : @"PASSWORD_HASH_INVALID"};
          }
        }
      }
      if ([op isEqual:@"getMe"])
        reply = @{@"id" : @27};
      if ([op isEqual:@"getChats"])
        reply = @{@"chat_ids" : @[ @11 ]};
      if ([op isEqual:@"getChat"])
        reply = @{@"id" : @11, @"title" : @"Fixture", @"type" : @{@"@type" : @"chatTypePrivate"}};
      if ([op isEqual:@"sendMessage"]) {
        NSDictionary *file = r[@"input_message_content"][@"document"][@"document"];
        if (file) {
          d[@"length"] = file[@"expected_size"];
          [[NSFileManager defaultManager] createFileAtPath:d[@"file"] contents:nil attributes:nil];
          d[@"handle"] = [NSFileHandle fileHandleForWritingAtPath:d[@"file"]];
          emit(d, @{
            @"@type" : @"updateFileGenerationStart",
            @"conversion" : file[@"conversion"],
            @"generation_id" : @"717171717171717171"
          });
          reply = @{
            @"chat_id" : @11,
            @"id" : @101,
            @"sending_state" : @{@"@type" : @"messageSendingStatePending"}
          };
        } else
          reply = @{@"chat_id" : @11, @"id" : @202};
      }
      if ([op isEqual:@"writeGeneratedFilePart"]) {
        NSFileHandle *f = d[@"handle"];
        NSData *chunk = [[NSData alloc] initWithBase64EncodedString:r[@"data"] options:0];
        if ([f offsetInFile] != [r[@"offset"] unsignedLongLongValue] || !chunk || chunk.length > 262144)
          abort();
        [f writeData:chunk];
      }
      if ([op isEqual:@"finishFileGeneration"]) {
        NSFileHandle *f = d[@"handle"];
        if (r[@"error"] || [f offsetInFile] != [d[@"length"] unsignedLongLongValue])
          abort();
        [f closeFile];
        if (dir) {
          NSFileManager *fm = [NSFileManager defaultManager];
          if ([fm fileExistsAtPath:remote] && ![fm removeItemAtPath:remote error:nil])
            abort();
          if (![fm copyItemAtPath:d[@"file"] toPath:remote error:nil])
            abort();
          NSString *prior = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"sends"]
                                                      encoding:NSUTF8StringEncoding error:nil];
          mark(dir, @"sends", @(prior.integerValue + 1));
        }
        if (!dir || !exists(dir, @"lose-receipt"))
          emit(
            d, @{
              @"@type" : @"updateMessageSendSucceeded",
              @"old_message_id" : @101,
              @"message" : @{@"chat_id" : @11, @"id" : @102}
            });
      }
      if ([op isEqual:@"getMessage"] || [op isEqual:@"getChatHistory"]) {
        NSDictionary *m = @{
          @"id" : @102,
          @"chat_id" : @11,
          @"date" : @1,
          @"is_outgoing" : @YES,
          @"can_be_saved" : @YES,
          @"content" : @{
            @"@type" : @"messageDocument",
            @"document" :
                @{@"file_name" : @"isolated.bin", @"document" : @{@"id" : @4, @"size" : d[@"length"] ?: @0, @"remote": @{@"unique_id":@"fixture-document"}}}
          }
        };
        reply = [op isEqual:@"getMessage"] ? m : @{@"messages" : @[ m ]};
      }
      if ((dir || [d[@"length"] longLongValue] > (2 << 20)) && ([op isEqual:@"downloadFile"] || [op isEqual:@"getFileDownloadedPrefixSize"] ||
                  [op isEqual:@"readFilePart"])) {
        reply = probeFile(d, r);
        if (!reply) return;
      } else if ([op isEqual:@"downloadFile"])
        reply = @{
          @"id" : @4,
          @"size" : d[@"length"],
          @"local" : @{@"is_downloading_completed" : @YES, @"path" : d[@"file"]}
        };
      NSMutableDictionary *out = [reply mutableCopy];
      out[@"@extra"] = r[@"@extra"];
      emit(d, out);
    }
  }
}
