// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

#import "LLASN1DER.h"

NSErrorDomain const LLErrorDomain = @"dev.layloc.core.error";

static NSError *LLMakeError(LLErrorCode code, NSString *description) {
    return [NSError errorWithDomain:LLErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

BOOL LLDERReadElement(const uint8_t *bytes,
                      NSUInteger limit,
                      NSUInteger offset,
                      LLDERElement *outElement,
                      NSError * _Nullable * _Nullable error) {
    if (!bytes || offset > limit || limit - offset < 2) {
        if (error) *error = LLMakeError(LLErrorInvalidASN1, @"Truncated ASN.1 DER element");
        return NO;
    }

    uint8_t tag = bytes[offset];
    uint8_t firstLen = bytes[offset + 1];
    NSUInteger cursor = offset + 2;
    NSUInteger valueLen = 0;

    if ((firstLen & 0x80) == 0) {
        valueLen = firstLen;
    } else {
        uint8_t octets = firstLen & 0x7F;
        if (octets == 0 || octets > 4 || limit - cursor < octets) {
            if (error) *error = LLMakeError(LLErrorInvalidASN1, @"Unsupported or truncated DER length");
            return NO;
        }
        for (uint8_t i = 0; i < octets; i++) {
            valueLen = (valueLen << 8) | bytes[cursor++];
        }
    }

    if (valueLen > limit - cursor) {
        if (error) *error = LLMakeError(LLErrorInvalidASN1, @"DER element exceeds container bounds");
        return NO;
    }

    if (outElement) {
        outElement->tag = tag;
        outElement->headerLength = cursor - offset;
        outElement->valueOffset = cursor;
        outElement->valueLength = valueLen;
        outElement->endOffset = cursor + valueLen;
    }
    return YES;
}

NSArray<NSData *> * _Nullable LLDERExtractPKCS7Certificates(NSData *pkcs7Data,
                                                            NSError * _Nullable * _Nullable error) {
    if (pkcs7Data.length == 0) {
        if (error) *error = LLMakeError(LLErrorInvalidASN1, @"Empty PKCS#7 container");
        return nil;
    }

    const uint8_t *bytes = pkcs7Data.bytes;
    NSUInteger total = pkcs7Data.length;

    LLDERElement contentInfo;
    if (!LLDERReadElement(bytes, total, 0, &contentInfo, error) ||
        contentInfo.tag != 0x30 ||
        contentInfo.endOffset != total) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Invalid PKCS#7 ContentInfo");
        return nil;
    }

    LLDERElement contentType;
    if (!LLDERReadElement(bytes, contentInfo.endOffset, contentInfo.valueOffset, &contentType, error) ||
        contentType.tag != 0x06) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Missing PKCS#7 contentType OID");
        return nil;
    }

    static const uint8_t kSignedDataOID[] = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02};
    if (contentType.valueLength != sizeof(kSignedDataOID) ||
        memcmp(bytes + contentType.valueOffset, kSignedDataOID, sizeof(kSignedDataOID)) != 0) {
        if (error) *error = LLMakeError(LLErrorInvalidASN1, @"PKCS#7 container is not SignedData");
        return nil;
    }

    LLDERElement explicitContent;
    if (!LLDERReadElement(bytes, contentInfo.endOffset, contentType.endOffset, &explicitContent, error) ||
        explicitContent.tag != 0xA0) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Missing PKCS#7 SignedData wrapper");
        return nil;
    }

    LLDERElement signedData;
    if (!LLDERReadElement(bytes, explicitContent.endOffset, explicitContent.valueOffset, &signedData, error) ||
        signedData.tag != 0x30) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Invalid SignedData sequence");
        return nil;
    }

    NSUInteger cursor = signedData.valueOffset;
    LLDERElement version, digestAlgs, encapContent;
    if (!LLDERReadElement(bytes, signedData.endOffset, cursor, &version, error) || version.tag != 0x02) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Missing SignedData version");
        return nil;
    }
    cursor = version.endOffset;

    if (!LLDERReadElement(bytes, signedData.endOffset, cursor, &digestAlgs, error) || digestAlgs.tag != 0x31) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Missing SignedData digestAlgorithms");
        return nil;
    }
    cursor = digestAlgs.endOffset;

    if (!LLDERReadElement(bytes, signedData.endOffset, cursor, &encapContent, error) || encapContent.tag != 0x30) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidASN1, @"Missing SignedData encapContentInfo");
        return nil;
    }
    cursor = encapContent.endOffset;

    NSMutableArray<NSData *> *certs = [NSMutableArray array];
    while (cursor < signedData.endOffset) {
        LLDERElement field;
        if (!LLDERReadElement(bytes, signedData.endOffset, cursor, &field, error)) {
            return nil;
        }
        if (field.tag == 0xA0) {
            NSUInteger certCursor = field.valueOffset;
            while (certCursor < field.endOffset) {
                LLDERElement certEl;
                if (!LLDERReadElement(bytes, field.endOffset, certCursor, &certEl, error)) {
                    return nil;
                }
                if (certEl.tag == 0x30) {
                    NSData *certDER = [NSData dataWithBytes:bytes + certCursor
                                                     length:certEl.endOffset - certCursor];
                    [certs addObject:certDER];
                }
                certCursor = certEl.endOffset;
            }
            break;
        }
        cursor = field.endOffset;
    }

    if (certs.count == 0) {
        if (error) *error = LLMakeError(LLErrorInvalidIdentity, @"PKCS#7 container has no certificates");
        return nil;
    }
    return [certs copy];
}

BOOL LLDERUnwrapPKCS8PrivateKey(NSData *pkcs8Data,
                                NSData * _Nullable * _Nullable outAlgorithmOID,
                                NSData * _Nullable * _Nullable outParameterOID,
                                NSData * _Nullable * _Nullable outInnerKeyData,
                                NSError * _Nullable * _Nullable error) {
    const uint8_t *bytes = pkcs8Data.bytes;
    NSUInteger total = pkcs8Data.length;

    LLDERElement root;
    if (!LLDERReadElement(bytes, total, 0, &root, error) ||
        root.tag != 0x30 ||
        root.endOffset != total) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Private key must be unencrypted DER PKCS#8");
        return NO;
    }

    LLDERElement version, algSeq, keyOctet;
    if (!LLDERReadElement(bytes, root.endOffset, root.valueOffset, &version, error) || version.tag != 0x02) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Invalid PKCS#8 version");
        return NO;
    }
    if (!LLDERReadElement(bytes, root.endOffset, version.endOffset, &algSeq, error) || algSeq.tag != 0x30) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Invalid PKCS#8 algorithm identifier");
        return NO;
    }
    if (!LLDERReadElement(bytes, root.endOffset, algSeq.endOffset, &keyOctet, error) || keyOctet.tag != 0x04) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Invalid PKCS#8 private key octet string");
        return NO;
    }

    LLDERElement algOID;
    if (!LLDERReadElement(bytes, algSeq.endOffset, algSeq.valueOffset, &algOID, error) || algOID.tag != 0x06) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Missing PKCS#8 algorithm OID");
        return NO;
    }

    NSData *paramOIDData = nil;
    if (algOID.endOffset < algSeq.endOffset) {
        LLDERElement paramEl;
        if (!LLDERReadElement(bytes, algSeq.endOffset, algOID.endOffset, &paramEl, error)) {
            return NO;
        }
        if (paramEl.tag == 0x06) {
            paramOIDData = [NSData dataWithBytes:bytes + paramEl.valueOffset length:paramEl.valueLength];
        }
    }

    if (outAlgorithmOID) {
        *outAlgorithmOID = [NSData dataWithBytes:bytes + algOID.valueOffset length:algOID.valueLength];
    }
    if (outParameterOID) {
        *outParameterOID = paramOIDData;
    }
    if (outInnerKeyData) {
        *outInnerKeyData = [NSData dataWithBytes:bytes + keyOctet.valueOffset length:keyOctet.valueLength];
    }
    return YES;
}

NSData * _Nullable LLDERExtractECP256PrivateScalar(NSData *sec1DER,
                                                   NSError * _Nullable * _Nullable error) {
    const uint8_t *bytes = sec1DER.bytes;
    NSUInteger total = sec1DER.length;

    LLDERElement seq;
    if (!LLDERReadElement(bytes, total, 0, &seq, error) || seq.tag != 0x30 || seq.endOffset != total) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Invalid SEC1 ECPrivateKey");
        return nil;
    }

    LLDERElement version, privOctet;
    if (!LLDERReadElement(bytes, seq.endOffset, seq.valueOffset, &version, error) ||
        version.tag != 0x02 ||
        version.valueLength != 1 ||
        bytes[version.valueOffset] != 1) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Unsupported ECPrivateKey version");
        return nil;
    }

    if (!LLDERReadElement(bytes, seq.endOffset, version.endOffset, &privOctet, error) ||
        privOctet.tag != 0x04 ||
        privOctet.valueLength == 0 ||
        privOctet.valueLength > 32) {
        if (error && !*error) *error = LLMakeError(LLErrorInvalidIdentity, @"Invalid P-256 private scalar length");
        return nil;
    }

    uint8_t scalar[32];
    memset(scalar, 0, sizeof(scalar));
    memcpy(scalar + (32 - privOctet.valueLength), bytes + privOctet.valueOffset, privOctet.valueLength);
    return [NSData dataWithBytes:scalar length:sizeof(scalar)];
}

static BOOL LLCopyDERIntegerTo32Bytes(const uint8_t *bytes,
                                      NSUInteger length,
                                      uint8_t out32[32]) {
    while (length > 0 && bytes[0] == 0x00) {
        bytes++;
        length--;
    }
    if (length == 0 || length > 32) {
        return NO;
    }
    memset(out32, 0, 32);
    memcpy(out32 + (32 - length), bytes, length);
    return YES;
}

NSData * _Nullable LLDERDecodeECDSASignatureToRawRS(NSData *derSignature,
                                                    NSError * _Nullable * _Nullable error) {
    const uint8_t *bytes = derSignature.bytes;
    NSUInteger total = derSignature.length;

    LLDERElement seq;
    if (!LLDERReadElement(bytes, total, 0, &seq, error) || seq.tag != 0x30 || seq.endOffset != total) {
        if (error && !*error) *error = LLMakeError(LLErrorSigningFailed, @"Invalid DER ECDSA signature");
        return nil;
    }

    LLDERElement rEl, sEl;
    if (!LLDERReadElement(bytes, seq.endOffset, seq.valueOffset, &rEl, error) || rEl.tag != 0x02) {
        if (error && !*error) *error = LLMakeError(LLErrorSigningFailed, @"Missing ECDSA r integer");
        return nil;
    }
    if (!LLDERReadElement(bytes, seq.endOffset, rEl.endOffset, &sEl, error) ||
        sEl.tag != 0x02 ||
        sEl.endOffset != seq.endOffset) {
        if (error && !*error) *error = LLMakeError(LLErrorSigningFailed, @"Missing ECDSA s integer");
        return nil;
    }

    uint8_t raw[64];
    if (!LLCopyDERIntegerTo32Bytes(bytes + rEl.valueOffset, rEl.valueLength, raw) ||
        !LLCopyDERIntegerTo32Bytes(bytes + sEl.valueOffset, sEl.valueLength, raw + 32)) {
        if (error) *error = LLMakeError(LLErrorSigningFailed, @"ECDSA signature component out of P-256 range");
        return nil;
    }
    return [NSData dataWithBytes:raw length:sizeof(raw)];
}

BOOL LLDERIsCertificateCA(NSData *certificateDER) {
    const uint8_t *bytes = certificateDER.bytes;
    NSUInteger total = certificateDER.length;

    LLDERElement certSeq, tbsSeq;
    if (!LLDERReadElement(bytes, total, 0, &certSeq, nil) || certSeq.tag != 0x30) return NO;
    if (!LLDERReadElement(bytes, certSeq.endOffset, certSeq.valueOffset, &tbsSeq, nil) || tbsSeq.tag != 0x30) return NO;

    NSUInteger cursor = tbsSeq.valueOffset;
    while (cursor < tbsSeq.endOffset) {
        LLDERElement field;
        if (!LLDERReadElement(bytes, tbsSeq.endOffset, cursor, &field, nil)) return NO;
        if (field.tag == 0xA3) {
            LLDERElement extSeq;
            if (!LLDERReadElement(bytes, field.endOffset, field.valueOffset, &extSeq, nil) || extSeq.tag != 0x30) {
                return NO;
            }
            static const uint8_t kBasicConstraintsOID[] = {0x55, 0x1D, 0x13};
            NSUInteger extCursor = extSeq.valueOffset;
            while (extCursor < extSeq.endOffset) {
                LLDERElement ext;
                if (!LLDERReadElement(bytes, extSeq.endOffset, extCursor, &ext, nil) || ext.tag != 0x30) break;
                LLDERElement oid;
                if (LLDERReadElement(bytes, ext.endOffset, ext.valueOffset, &oid, nil) &&
                    oid.tag == 0x06 &&
                    oid.valueLength == sizeof(kBasicConstraintsOID) &&
                    memcmp(bytes + oid.valueOffset, kBasicConstraintsOID, sizeof(kBasicConstraintsOID)) == 0) {
                    NSUInteger valCursor = oid.endOffset;
                    LLDERElement next;
                    if (!LLDERReadElement(bytes, ext.endOffset, valCursor, &next, nil)) return NO;
                    if (next.tag == 0x01) {
                        valCursor = next.endOffset;
                        if (!LLDERReadElement(bytes, ext.endOffset, valCursor, &next, nil)) return NO;
                    }
                    if (next.tag == 0x04) {
                        LLDERElement bcSeq;
                        if (LLDERReadElement(bytes, next.endOffset, next.valueOffset, &bcSeq, nil) &&
                            bcSeq.tag == 0x30 &&
                            bcSeq.valueLength > 0) {
                            LLDERElement caBool;
                            if (LLDERReadElement(bytes, bcSeq.endOffset, bcSeq.valueOffset, &caBool, nil) &&
                                caBool.tag == 0x01 &&
                                caBool.valueLength == 1) {
                                return bytes[caBool.valueOffset] != 0x00;
                            }
                        }
                    }
                    return NO;
                }
                extCursor = ext.endOffset;
            }
            return NO;
        }
        cursor = field.endOffset;
    }
    return NO;
}

NSData * _Nullable LLPEMDecodeBlock(NSData *pemData,
                                    NSString * _Nullable * _Nullable outLabel,
                                    NSError * _Nullable * _Nullable error) {
    NSString *text = [[NSString alloc] initWithData:pemData encoding:NSUTF8StringEncoding];
    if (!text) {
        text = [[NSString alloc] initWithData:pemData encoding:NSASCIIStringEncoding];
    }
    if (!text) {
        if (error) *error = LLMakeError(LLErrorInvalidPEM, @"Unable to decode PEM text");
        return nil;
    }

    NSRange beginPrefix = [text rangeOfString:@"-----BEGIN "];
    if (beginPrefix.location == NSNotFound) {
        if (error) *error = LLMakeError(LLErrorInvalidPEM, @"Missing PEM BEGIN header");
        return nil;
    }
    NSUInteger labelStart = NSMaxRange(beginPrefix);
    NSRange beginSuffix = [text rangeOfString:@"-----"
                                      options:0
                                        range:NSMakeRange(labelStart, text.length - labelStart)];
    if (beginSuffix.location == NSNotFound) {
        if (error) *error = LLMakeError(LLErrorInvalidPEM, @"Malformed PEM BEGIN header");
        return nil;
    }

    NSString *label = [text substringWithRange:NSMakeRange(labelStart, beginSuffix.location - labelStart)];
    NSString *endMarker = [NSString stringWithFormat:@"-----END %@-----", label];
    NSUInteger bodyStart = NSMaxRange(beginSuffix);
    NSRange endRange = [text rangeOfString:endMarker
                                   options:0
                                     range:NSMakeRange(bodyStart, text.length - bodyStart)];
    if (endRange.location == NSNotFound) {
        if (error) *error = LLMakeError(LLErrorInvalidPEM, @"Missing PEM END footer");
        return nil;
    }

    NSString *base64Body = [text substringWithRange:NSMakeRange(bodyStart, endRange.location - bodyStart)];
    NSData *der = [[NSData alloc] initWithBase64EncodedString:base64Body
                                                      options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (der.length == 0) {
        if (error) *error = LLMakeError(LLErrorInvalidPEM, @"Invalid Base64 data in PEM block");
        return nil;
    }
    if (outLabel) {
        *outLabel = label;
    }
    return der;
}
