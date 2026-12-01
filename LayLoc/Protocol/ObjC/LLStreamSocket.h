// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LLStreamSocket : NSObject

@property (nonatomic, assign, readonly, getter=isClosed) BOOL closed;

- (instancetype)initWithFileDescriptor:(int)fd NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (BOOL)writeData:(NSData *)data
          timeout:(NSTimeInterval)timeout
            error:(NSError * _Nullable * _Nullable)error;

- (nullable NSData *)readExactLength:(NSUInteger)length
                             timeout:(NSTimeInterval)timeout
                            timedOut:(BOOL * _Nullable)timedOut
                               error:(NSError * _Nullable * _Nullable)error;

- (void)nudge;
- (void)close;

@end

NS_ASSUME_NONNULL_END
