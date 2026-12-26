// Offline TDJSON test double for the macOS smoke test only.
#import <Foundation/Foundation.h>
#include <unistd.h>
void *td_json_client_create(void) {
  @autoreleasepool {
    return (__bridge_retained void *)[@{@"q" : [NSMutableArray array]} mutableCopy];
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
void td_json_client_send(void *c, const char *s) {
  @autoreleasepool {
    NSMutableDictionary *d = (__bridge id)c;
    NSDictionary *r = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:s length:strlen(s)]
                                                      options:0
                                                        error:nil];
    NSString *op = r[@"@type"];
    @synchronized(d) {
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
      if ([op isEqual:@"downloadFile"])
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
