// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import <Foundation/Foundation.h>
#import "LLStreamSocket.h"

NS_ASSUME_NONNULL_BEGIN

@interface LLVirtualAccessoryTransport : NSObject
@property(nonatomic, strong, readonly) LLStreamSocket *socket;
@property(nonatomic, copy, readonly) NSString *connectionUUID;
@property(nonatomic, copy, readonly) NSString *endpointUUID;

- (nullable instancetype)initWithEventHandler:(nullable void (^)(NSString *, NSDictionary<NSString *, id> *))handler
                                       error:(NSError * _Nullable * _Nullable)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (void)close;
@end

NS_ASSUME_NONNULL_END
