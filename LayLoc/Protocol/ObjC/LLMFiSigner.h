// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LLMFiSigner : NSObject

@property (nonatomic, copy, readonly) NSData *certificateContainerData;
@property (nonatomic, copy, readonly) NSString *leafSubjectSummary;
@property (nonatomic, assign, readonly) NSUInteger certificateCount;

- (nullable instancetype)initWithCertificateData:(NSData *)pkcs7Data
                                  privateKeyData:(NSData *)pkcs8Data
                                           error:(NSError * _Nullable * _Nullable)error NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

- (nullable NSData *)signChallenge:(NSData *)challenge
                             error:(NSError * _Nullable * _Nullable)error;

- (BOOL)verifyRawSignature:(NSData *)rawRS
              forChallenge:(NSData *)challenge
                     error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
