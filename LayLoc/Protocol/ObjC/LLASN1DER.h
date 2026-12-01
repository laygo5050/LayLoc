// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const LLErrorDomain;

typedef NS_ERROR_ENUM(LLErrorDomain, LLErrorCode) {
    LLErrorInvalidASN1 = 1001,
    LLErrorInvalidPEM = 1002,
    LLErrorInvalidIdentity = 1003,
    LLErrorInvalidChallenge = 1004,
    LLErrorSigningFailed = 1005,
    LLErrorSocketIO = 2002,
    LLErrorSocketTimeout = 2003,
    LLErrorSocketClosed = 2004,
    LLErrorIAP2Protocol = 4001,
};

typedef struct {
    uint8_t tag;
    NSUInteger headerLength;
    NSUInteger valueOffset;
    NSUInteger valueLength;
    NSUInteger endOffset;
} LLDERElement;

BOOL LLDERReadElement(const uint8_t *bytes,
                      NSUInteger limit,
                      NSUInteger offset,
                      LLDERElement *outElement,
                      NSError * _Nullable * _Nullable error);

NSArray<NSData *> * _Nullable LLDERExtractPKCS7Certificates(NSData *pkcs7Data,
                                                            NSError * _Nullable * _Nullable error);

BOOL LLDERUnwrapPKCS8PrivateKey(NSData *pkcs8Data,
                                NSData * _Nullable * _Nullable outAlgorithmOID,
                                NSData * _Nullable * _Nullable outParameterOID,
                                NSData * _Nullable * _Nullable outInnerKeyData,
                                NSError * _Nullable * _Nullable error);

NSData * _Nullable LLDERExtractECP256PrivateScalar(NSData *sec1DER,
                                                   NSError * _Nullable * _Nullable error);

NSData * _Nullable LLDERDecodeECDSASignatureToRawRS(NSData *derSignature,
                                                    NSError * _Nullable * _Nullable error);

BOOL LLDERIsCertificateCA(NSData *certificateDER);

NSData * _Nullable LLPEMDecodeBlock(NSData *pemData,
                                    NSString * _Nullable * _Nullable outLabel,
                                    NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
