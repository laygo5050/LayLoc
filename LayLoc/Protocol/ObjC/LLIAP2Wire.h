// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(uint8_t, LLIAP2LinkFlags) {
    LLIAP2LinkFlagSYN = 0x80,
    LLIAP2LinkFlagACK = 0x40,
    LLIAP2LinkFlagEAK = 0x20,
    LLIAP2LinkFlagRST = 0x10,
};

@interface LLIAP2Packet : NSObject

@property (nonatomic, assign, readonly) uint8_t flags;
@property (nonatomic, assign, readonly) uint8_t sequence;
@property (nonatomic, assign, readonly) uint8_t acknowledgement;
@property (nonatomic, assign, readonly) uint8_t session;
@property (nonatomic, copy, readonly) NSData *payload;

- (instancetype)initWithFlags:(uint8_t)flags
                     sequence:(uint8_t)sequence
              acknowledgement:(uint8_t)acknowledgement
                      session:(uint8_t)session
                      payload:(nullable NSData *)payload NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

- (NSData *)encode;

+ (nullable instancetype)decodeFromData:(NSData *)raw
                                  error:(NSError * _Nullable * _Nullable)error;

+ (uint16_t)validateHeaderData:(NSData *)header9
                         error:(NSError * _Nullable * _Nullable)error;

@end

@interface LLIAP2Parameter : NSObject

@property (nonatomic, assign, readonly) uint16_t identifier;
@property (nonatomic, copy, readonly) NSData *data;

- (instancetype)initWithIdentifier:(uint16_t)identifier data:(NSData *)data;

+ (NSData *)encodeParameter:(uint16_t)identifier data:(nullable NSData *)data
    NS_SWIFT_NAME(encode(_:data:));
+ (nullable NSData *)encodeTextParameter:(uint16_t)identifier
                                  string:(NSString *)value
                                   error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(encodeText(_:string:));
+ (nullable NSArray<LLIAP2Parameter *> *)parseParametersFromData:(NSData *)raw
                                                           error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(parseParameters(from:));

@end

@interface LLIAP2Message : NSObject

@property (nonatomic, assign, readonly) uint16_t identifier;
@property (nonatomic, copy, readonly) NSData *body;

- (instancetype)initWithIdentifier:(uint16_t)identifier body:(nullable NSData *)body NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (NSData *)encode;

@end

@interface LLIAP2MessageBuffer : NSObject

- (nullable NSArray<LLIAP2Message *> *)feedData:(NSData *)data
                                          error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(feed(_:));

@end

NS_ASSUME_NONNULL_END
