import datetime as dt
import os
import struct

import pytest

from Tools.ProtocolPoC.layloc_poc.iap2_wire import (
    DETECTION_FRAME,
    IAP2Flags,
    IAP2Message,
    IAP2MessageAssembler,
    IAP2Packet,
    IAP2Parameter,
    IAP2ProtocolError,
    LoopbackAccessoryPeer,
    MSG_AUTH_CERT,
    MSG_AUTH_FAILED,
    MSG_AUTH_RESPONSE,
    MSG_AUTH_SUCCEEDED,
    MSG_IDENTIFICATION_ACCEPTED,
    MSG_IDENTIFICATION_INFO,
    MSG_LOCATION_INFO,
    MSG_REQ_AUTH_CERT,
    MSG_REQ_AUTH_CHALLENGE,
    MSG_START_IDENTIFICATION,
    MSG_START_LOCATION,
)
from Tools.ProtocolPoC.layloc_poc.mfi_signer import (
    MFiCredentialError,
    MFiSignerPoC,
    generate_ephemeral_test_credentials,
)
from Tools.ProtocolPoC.layloc_poc.nmea0183 import (
    TargetLocation,
    estimated_geoid_separation,
    generate_location_sentences,
    generate_void_sentences,
    verify_sentence_checksum,
)


def test_iap2_packet_roundtrip_and_checksum_validation():
    pkt = IAP2Packet(flags=IAP2Flags.ACK, sequence=42, acknowledgement=7, session=1, payload=b"\x40\x40\x00\x06\xAA\x00")
    raw = pkt.encode()
    decoded = IAP2Packet.decode(raw)
    assert decoded == pkt

    # Corrupt payload checksum
    bad = bytearray(raw)
    bad[-1] ^= 0x01
    with pytest.raises(IAP2ProtocolError):
        IAP2Packet.decode(bytes(bad))

    # Corrupt header checksum
    bad_hdr = bytearray(raw)
    bad_hdr[8] ^= 0xFF
    with pytest.raises(IAP2ProtocolError):
        IAP2Packet.decode(bytes(bad_hdr))


def test_iap2_message_assembler_handles_fragmentation_and_coalescing():
    m1 = IAP2Message(identifier=0xAA00, body=b"").encode()
    m2 = IAP2Message(identifier=0xAA02, body=IAP2Parameter(0, b"A" * 32).encode()).encode()
    combined = m1 + m2

    asm = IAP2MessageAssembler()
    assert asm.feed(combined[:4]) == []
    first = asm.feed(combined[4:10])
    assert len(first) == 1
    assert first[0].identifier == 0xAA00
    second = asm.feed(combined[10:])
    assert len(second) == 1
    assert second[0].identifier == 0xAA02


def test_mfi_signer_pkcs7_pkcs8_and_ecdsa_p256():
    p7b, pk8 = generate_ephemeral_test_credentials()
    signer = MFiSignerPoC.from_der(p7b, pk8)
    assert signer.certificate_count == 2

    challenge = os.urandom(32)
    sig = signer.sign_challenge(challenge)
    assert len(sig) == 64
    assert MFiSignerPoC.verify_with_pkcs7(p7b, challenge, sig)

    # Wrong challenge fails verification
    bad_challenge = bytes([challenge[0] ^ 0xFF]) + challenge[1:]
    assert not MFiSignerPoC.verify_with_pkcs7(p7b, bad_challenge, sig)

    # Mismatched key pair rejected
    _, other_pk8 = generate_ephemeral_test_credentials()
    with pytest.raises(MFiCredentialError):
        MFiSignerPoC.from_der(p7b, other_pk8)


def test_full_loopback_iap2_mfi_nmea_session():
    p7b, pk8 = generate_ephemeral_test_credentials()
    signer = MFiSignerPoC.from_der(p7b, pk8)
    challenge = os.urandom(32)
    peer = LoopbackAccessoryPeer(cert_verifier=MFiSignerPoC.verify_with_pkcs7, challenge=challenge)

    # 1. Detection frame echo
    echo = peer.feed_bytes(DETECTION_FRAME)
    assert echo == DETECTION_FRAME
    assert peer.state.detection_echoed

    # 2. SYN handshake
    syn = IAP2Packet(flags=IAP2Flags.SYN, sequence=1, acknowledgement=0, session=0, payload=b"\x01\x01\x10\x00\x07\xD0\x00\x16\x05\x01\x00\x02").encode()
    resp = peer.feed_bytes(syn)
    assert peer.state.handshake_completed

    # Unpack peer responses -> expect SYN|ACK then 0xAA00
    pkt1_len = IAP2Packet.validate_header(resp[:9])
    p_syn_ack = IAP2Packet.decode(resp[:pkt1_len])
    assert p_syn_ack.flags == (IAP2Flags.SYN | IAP2Flags.ACK)
    p_req_cert = IAP2Packet.decode(resp[pkt1_len:])
    msgs = IAP2MessageAssembler().feed(p_req_cert.payload)
    assert msgs[0].identifier == MSG_REQ_AUTH_CERT

    # 3. Send 0xAA01 certificate container
    cert_msg = IAP2Message(MSG_AUTH_CERT, IAP2Parameter(0, p7b).encode())
    resp2 = peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=2, acknowledgement=p_req_cert.sequence, session=1, payload=cert_msg.encode()).encode())
    # First packet is bare ACK, second is 0xAA02 challenge
    ack_len = IAP2Packet.validate_header(resp2[:9])
    chal_pkt = IAP2Packet.decode(resp2[ack_len:])
    chal_msg = IAP2MessageAssembler().feed(chal_pkt.payload)[0]
    assert chal_msg.identifier == MSG_REQ_AUTH_CHALLENGE
    chal_bytes = IAP2Parameter.parse_all(chal_msg.body)[0].data
    assert chal_bytes == challenge

    # 4. Sign challenge and send 0xAA03
    sig = signer.sign_challenge(chal_bytes)
    sig_msg = IAP2Message(MSG_AUTH_RESPONSE, IAP2Parameter(0, sig).encode())
    resp3 = peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=3, acknowledgement=chal_pkt.sequence, session=1, payload=sig_msg.encode()).encode())
    assert peer.state.authenticated
    ack3_len = IAP2Packet.validate_header(resp3[:9])
    asm3 = IAP2MessageAssembler()
    pos = ack3_len
    ctrl_msgs = []
    while pos < len(resp3):
        plen = IAP2Packet.validate_header(resp3[pos : pos + 9])
        pkt = IAP2Packet.decode(resp3[pos : pos + plen])
        ctrl_msgs.extend(asm3.feed(pkt.payload))
        pos += plen
    assert [m.identifier for m in ctrl_msgs] == [MSG_AUTH_SUCCEEDED, MSG_START_IDENTIFICATION]

    # 5. Send 0x1D01 IdentificationInformation -> expect 0x1D02 + 0xFFFA
    id_body = IAP2Parameter.encode_text(0, "LayLoc Virtual GPS") + IAP2Parameter(6, b"\xFF\xFB").encode()
    id_msg = IAP2Message(MSG_IDENTIFICATION_INFO, id_body)
    resp4 = peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=4, acknowledgement=0, session=1, payload=id_msg.encode()).encode())
    assert peer.state.identified and peer.state.location_requested
    ack4_len = IAP2Packet.validate_header(resp4[:9])
    asm4 = IAP2MessageAssembler()
    pos = ack4_len
    ctrl4 = []
    while pos < len(resp4):
        plen = IAP2Packet.validate_header(resp4[pos : pos + 9])
        ctrl4.extend(asm4.feed(IAP2Packet.decode(resp4[pos : pos + plen]).payload))
        pos += plen
    assert [m.identifier for m in ctrl4] == [MSG_IDENTIFICATION_ACCEPTED, MSG_START_LOCATION]

    # 6. Stream NMEA-0183 via 0xFFFB and finally send RST
    sentences = generate_location_sentences(TargetLocation(39.9042, 116.4074, 48.0, 2.5, 90.0))
    nmea_body = IAP2Parameter.encode_text(0, sentences[1]) + IAP2Parameter.encode_text(0, sentences[2])
    peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=5, acknowledgement=0, session=1, payload=IAP2Message(MSG_LOCATION_INFO, nmea_body).encode()).encode())
    assert len(peer.state.received_nmea) == 2
    assert all(verify_sentence_checksum(s) for s in peer.state.received_nmea)

    peer.feed_bytes(IAP2Packet(flags=IAP2Flags.RST, sequence=6, acknowledgement=0, session=0).encode())
    assert peer.state.reset_received


def test_loopback_peer_rejects_bad_signature_with_0xAA04():
    p7b, _ = generate_ephemeral_test_credentials()
    wrong_p7b, wrong_pk8 = generate_ephemeral_test_credentials()
    wrong_signer = MFiSignerPoC.from_der(wrong_p7b, wrong_pk8)

    peer = LoopbackAccessoryPeer(cert_verifier=MFiSignerPoC.verify_with_pkcs7, challenge=b"\x11" * 32)
    peer.feed_bytes(DETECTION_FRAME)
    peer.feed_bytes(IAP2Packet(flags=IAP2Flags.SYN, sequence=1, acknowledgement=0, session=0).encode())
    peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=2, acknowledgement=0, session=1, payload=IAP2Message(MSG_AUTH_CERT, IAP2Parameter(0, p7b).encode()).encode()).encode())

    bad_sig = wrong_signer.sign_challenge(b"\x11" * 32)
    resp = peer.feed_bytes(IAP2Packet(flags=IAP2Flags.ACK, sequence=3, acknowledgement=0, session=1, payload=IAP2Message(MSG_AUTH_RESPONSE, IAP2Parameter(0, bad_sig).encode()).encode()).encode())
    assert peer.state.auth_failed and not peer.state.authenticated
    ack_len = IAP2Packet.validate_header(resp[:9])
    fail_msg = IAP2MessageAssembler().feed(IAP2Packet.decode(resp[ack_len:]).payload)[0]
    assert fail_msg.identifier == MSG_AUTH_FAILED


def test_nmea_sentences_and_void_restoration():
    ts = dt.datetime(2026, 12, 1, 12, 34, 56, tzinfo=dt.timezone.utc)
    s = generate_location_sentences(TargetLocation(31.2304, 121.4737, 15.5, 3.2, 180.0), timestamp=ts)
    assert s[1].startswith("$GPGGA,123456.00,3113.8240,N,12128.4220,E,2,12,0.5,15.5,M,")
    assert s[2].startswith("$GPRMC,123456.00,A,3113.8240,N,12128.4220,E,3.2,180.0,011226,,,D")
    assert verify_sentence_checksum(s[1])
    assert verify_sentence_checksum(s[2])

    # Geoid sanity
    assert -150.0 < estimated_geoid_separation(31.2304, 121.4737) < 150.0

    void_s = generate_void_sentences(timestamp=ts)
    assert ",0,00,99.9," in void_s[1]
    assert ",V,,,,," in void_s[2]
    assert verify_sentence_checksum(void_s[1]) and verify_sentence_checksum(void_s[2])
