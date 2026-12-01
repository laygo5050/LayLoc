"""MFi-v3 ASN.1 DER / PKCS#7 / PKCS#8 ECDSA P-256 verification and test-only ephemeral fixture helper.

IMPORTANT:
- Production LayLoc NEVER bundles any MFi-v3 certificates or private keys.
- `generate_ephemeral_test_credentials()` exists strictly for in-memory automated testing
  of the ASN.1 DER / PKCS#7 / PKCS#8 / ECDSA P-256 signing & verification pipeline.
"""

from __future__ import annotations

import datetime as dt
from dataclasses import dataclass
from typing import Tuple

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import (
    decode_dss_signature,
    encode_dss_signature,
)
from cryptography.hazmat.primitives.serialization import pkcs7
from cryptography.x509.oid import NameOID


class MFiCredentialError(ValueError):
    """Raised when PKCS#7 or PKCS#8 input fails validation or signing."""


def extract_pkcs7_certificates(pkcs7_der: bytes) -> list[x509.Certificate]:
    if not pkcs7_der:
        raise MFiCredentialError("Empty PKCS#7 container")
    try:
        certs = pkcs7.load_der_pkcs7_certificates(pkcs7_der)
    except Exception as exc:
        raise MFiCredentialError(f"Invalid PKCS#7 DER container: {exc}") from exc
    if not certs:
        raise MFiCredentialError("PKCS#7 container holds zero certificates")
    return certs


def _is_ca_cert(cert: x509.Certificate) -> bool:
    try:
        bc = cert.extensions.get_extension_for_class(x509.BasicConstraints).value
        return bool(bc.ca)
    except x509.ExtensionNotFound:
        return False


def raw_rs_to_der(raw_rs: bytes) -> bytes:
    if len(raw_rs) != 64:
        raise MFiCredentialError("Expected 64-byte raw r||s signature")
    r = int.from_bytes(raw_rs[:32], "big")
    s = int.from_bytes(raw_rs[32:], "big")
    return encode_dss_signature(r, s)


def der_to_raw_rs(der_sig: bytes) -> bytes:
    r, s = decode_dss_signature(der_sig)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


@dataclass
class MFiSignerPoC:
    certificate_container_der: bytes
    private_key: ec.EllipticCurvePrivateKey
    leaf_certificate: x509.Certificate
    certificate_count: int

    @classmethod
    def from_der(cls, pkcs7_der: bytes, pkcs8_der: bytes) -> "MFiSignerPoC":
        if not (1 <= len(pkcs7_der) <= 16384) or not (1 <= len(pkcs8_der) <= 16384):
            raise MFiCredentialError("Identity blobs must be 1..16384 bytes")

        certs = extract_pkcs7_certificates(pkcs7_der)
        try:
            key = serialization.load_der_private_key(pkcs8_der, password=None)
        except Exception as exc:
            raise MFiCredentialError(f"Invalid unencrypted PKCS#8 private key: {exc}") from exc

        if not isinstance(key, ec.EllipticCurvePrivateKey) or not isinstance(
            key.curve, ec.SECP256R1
        ):
            raise MFiCredentialError("Private key must be EC P-256 (prime256v1)")

        priv_nums = key.private_numbers().public_numbers
        matches: list[x509.Certificate] = []
        for cert in certs:
            if _is_ca_cert(cert):
                continue
            pub = cert.public_key()
            if not isinstance(pub, ec.EllipticCurvePublicKey) or not isinstance(
                pub.curve, ec.SECP256R1
            ):
                continue
            pub_nums = pub.public_numbers()
            if pub_nums.x == priv_nums.x and pub_nums.y == priv_nums.y:
                matches.append(cert)

        if len(matches) != 1:
            raise MFiCredentialError(
                "Private key must match exactly one non-CA P-256 leaf certificate"
            )

        return cls(
            certificate_container_der=pkcs7_der,
            private_key=key,
            leaf_certificate=matches[0],
            certificate_count=len(certs),
        )

    def sign_challenge(self, challenge_digest32: bytes) -> bytes:
        if len(challenge_digest32) != 32:
            raise MFiCredentialError("MFi-v3 challenge must be exactly 32 bytes")
        # Sign prehashed SHA-256 digest matching Apple iAP2 0xAA02 / SecKeyAlgorithmECDSASignatureDigestX962SHA256
        from cryptography.hazmat.primitives.asymmetric import utils

        der_sig = self.private_key.sign(
            challenge_digest32,
            ec.ECDSA(utils.Prehashed(hashes.SHA256())),
        )
        return der_to_raw_rs(der_sig)

    @staticmethod
    def verify_with_pkcs7(pkcs7_der: bytes, challenge_digest32: bytes, raw_rs: bytes) -> bool:
        if len(challenge_digest32) != 32 or len(raw_rs) != 64:
            return False
        try:
            certs = extract_pkcs7_certificates(pkcs7_der)
            der_sig = raw_rs_to_der(raw_rs)
            from cryptography.hazmat.primitives.asymmetric import utils

            for cert in certs:
                if _is_ca_cert(cert):
                    continue
                pub = cert.public_key()
                if isinstance(pub, ec.EllipticCurvePublicKey):
                    try:
                        pub.verify(
                            der_sig,
                            challenge_digest32,
                            ec.ECDSA(utils.Prehashed(hashes.SHA256())),
                        )
                        return True
                    except Exception:
                        continue
            return False
        except Exception:
            return False


def generate_ephemeral_test_credentials() -> Tuple[bytes, bytes]:
    """Generates an ephemeral self-signed test CA + P-256 leaf cert in DER PKCS#7 + PKCS#8.

    Strictly for automated unit testing of ASN.1/PKCS#7/PKCS#8/ECDSA plumbing;
    never accepted by Apple production iOS accessoryd.
    """
    now = dt.datetime.now(dt.timezone.utc)
    ca_key = ec.generate_private_key(ec.SECP256R1())
    ca_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "LayLoc Ephemeral Test CA")])
    ca_cert = (
        x509.CertificateBuilder()
        .subject_name(ca_name)
        .issuer_name(ca_name)
        .public_key(ca_key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - dt.timedelta(days=1))
        .not_valid_after(now + dt.timedelta(days=7))
        .add_extension(x509.BasicConstraints(ca=True, path_length=0), critical=True)
        .sign(ca_key, hashes.SHA256())
    )

    leaf_key = ec.generate_private_key(ec.SECP256R1())
    leaf_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "LayLoc Ephemeral Test Leaf")])
    leaf_cert = (
        x509.CertificateBuilder()
        .subject_name(leaf_name)
        .issuer_name(ca_name)
        .public_key(leaf_key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - dt.timedelta(days=1))
        .not_valid_after(now + dt.timedelta(days=7))
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .sign(ca_key, hashes.SHA256())
    )

    pkcs7_der = pkcs7.serialize_certificates([leaf_cert, ca_cert], serialization.Encoding.DER)
    pkcs8_der = leaf_key.private_bytes(
        encoding=serialization.Encoding.DER,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    return pkcs7_der, pkcs8_der
