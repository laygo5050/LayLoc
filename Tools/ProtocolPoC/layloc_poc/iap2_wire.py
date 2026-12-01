"""Byte-accurate iAP2 link-layer, control-message, TLV codec, and stateful loopback peer."""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from enum import IntFlag
from typing import Callable, Optional


DETECTION_FRAME = bytes([0xFF, 0x55, 0x02, 0x00, 0xEE, 0x10])

MSG_START_IDENTIFICATION = 0x1D00
MSG_IDENTIFICATION_INFO = 0x1D01
MSG_IDENTIFICATION_ACCEPTED = 0x1D02
MSG_IDENTIFICATION_REJECTED = 0x1D03

MSG_REQ_AUTH_CERT = 0xAA00
MSG_AUTH_CERT = 0xAA01
MSG_REQ_AUTH_CHALLENGE = 0xAA02
MSG_AUTH_RESPONSE = 0xAA03
MSG_AUTH_FAILED = 0xAA04
MSG_AUTH_SUCCEEDED = 0xAA05

MSG_START_LOCATION = 0xFFFA
MSG_LOCATION_INFO = 0xFFFB
MSG_STOP_LOCATION = 0xFFFC


class IAP2Flags(IntFlag):
    SYN = 0x80
    ACK = 0x40
    EAK = 0x20
    RST = 0x10


class IAP2ProtocolError(ValueError):
    """Raised when iAP2 framing, checksums, or TLV encoding are invalid."""


def additive_checksum(data: bytes) -> int:
    return (256 - (sum(data) & 0xFF)) & 0xFF


def verify_zero_sum(data: bytes) -> bool:
    return (sum(data) & 0xFF) == 0


@dataclass(frozen=True)
class IAP2Packet:
    flags: int
    sequence: int
    acknowledgement: int
    session: int
    payload: bytes = b""

    def encode(self) -> bytes:
        if len(self.payload) > 65535 - 10:
            raise IAP2ProtocolError("Payload exceeds maximum iAP2 packet length")
        has_payload = len(self.payload) > 0
        total_size = 9 + len(self.payload) + (1 if has_payload else 0)
        header = bytearray(
            [
                0xFF,
                0x5A,
                (total_size >> 8) & 0xFF,
                total_size & 0xFF,
                self.flags & 0xFF,
                self.sequence & 0xFF,
                self.acknowledgement & 0xFF,
                self.session & 0xFF,
            ]
        )
        header.append(additive_checksum(bytes(header)))
        if not has_payload:
            return bytes(header)
        return bytes(header) + self.payload + bytes([additive_checksum(self.payload)])

    @classmethod
    def validate_header(cls, header9: bytes) -> int:
        if len(header9) != 9:
            raise IAP2ProtocolError("Truncated iAP2 link header")
        if header9[0] != 0xFF or header9[1] != 0x5A:
            raise IAP2ProtocolError("Bad iAP2 link marker")
        size = (header9[2] << 8) | header9[3]
        if not verify_zero_sum(header9) or size < 9 or size > 4096 or size == 10:
            raise IAP2ProtocolError("Invalid iAP2 header checksum or length")
        return size

    @classmethod
    def decode(cls, raw: bytes) -> "IAP2Packet":
        if len(raw) < 9:
            raise IAP2ProtocolError("Truncated iAP2 packet")
        size = cls.validate_header(raw[:9])
        if size != len(raw):
            raise IAP2ProtocolError("iAP2 packet length mismatch")
        if len(raw) == 9:
            payload = b""
        else:
            if not verify_zero_sum(raw[9:]):
                raise IAP2ProtocolError("Bad iAP2 payload checksum")
            payload = raw[9:-1]
        return cls(
            flags=raw[4],
            sequence=raw[5],
            acknowledgement=raw[6],
            session=raw[7],
            payload=payload,
        )


@dataclass(frozen=True)
class IAP2Parameter:
    identifier: int
    data: bytes

    def encode(self) -> bytes:
        total = 4 + len(self.data)
        if total > 0xFFFF:
            raise IAP2ProtocolError("Parameter exceeds 64KiB limit")
        return struct.pack(">HH", total, self.identifier) + self.data

    @classmethod
    def encode_text(cls, identifier: int, text: str) -> bytes:
        return cls(identifier, text.encode("utf-8") + b"\x00").encode()

    @classmethod
    def parse_all(cls, raw: bytes) -> list["IAP2Parameter"]:
        params: list[IAP2Parameter] = []
        offset = 0
        while offset < len(raw):
            if len(raw) - offset < 4:
                raise IAP2ProtocolError("Truncated TLV parameter header")
            total, ident = struct.unpack_from(">HH", raw, offset)
            if total < 4 or offset + total > len(raw):
                raise IAP2ProtocolError("Invalid TLV parameter length")
            params.append(cls(identifier=ident, data=raw[offset + 4 : offset + total]))
            offset += total
        return params


@dataclass(frozen=True)
class IAP2Message:
    identifier: int
    body: bytes = b""

    def encode(self) -> bytes:
        total = 6 + len(self.body)
        if total > 0xFFFF:
            raise IAP2ProtocolError("Control message exceeds 64KiB limit")
        return b"\x40\x40" + struct.pack(">HH", total, self.identifier) + self.body


class IAP2MessageAssembler:
    """Reassembles iAP2 control messages (`40 40 ...`) across packet boundaries."""

    def __init__(self) -> None:
        self._buf = bytearray()

    def feed(self, chunk: bytes) -> list[IAP2Message]:
        if chunk:
            self._buf.extend(chunk)
        out: list[IAP2Message] = []
        while len(self._buf) >= 6:
            if self._buf[0] != 0x40 or self._buf[1] != 0x40:
                raise IAP2ProtocolError("Invalid control message sync bytes")
            total, ident = struct.unpack_from(">HH", self._buf, 2)
            if total < 6:
                raise IAP2ProtocolError("Invalid control message length")
            if len(self._buf) < total:
                break
            body = bytes(self._buf[6:total])
            del self._buf[:total]
            out.append(IAP2Message(identifier=ident, body=body))
        return out


@dataclass
class LoopbackPeerResult:
    detection_echoed: bool = False
    handshake_completed: bool = False
    authenticated: bool = False
    auth_failed: bool = False
    identified: bool = False
    location_requested: bool = False
    location_stopped: bool = False
    reset_received: bool = False
    received_nmea: list[str] = field(default_factory=list)


class LoopbackAccessoryPeer:
    """Deterministic in-process peer emulating iOS accessoryd for PoC verification."""

    def __init__(
        self,
        cert_verifier: Callable[[bytes, bytes, bytes], bool],
        challenge: bytes,
    ) -> None:
        if len(challenge) != 32:
            raise ValueError("Challenge must be 32 bytes")
        self._cert_verifier = cert_verifier
        self._challenge = challenge
        self._rx_buf = bytearray()
        self._assembler = IAP2MessageAssembler()
        self._peer_seq = 10
        self._client_seq = 0
        self._cert_blob: Optional[bytes] = None
        self.state = LoopbackPeerResult()

    def feed_bytes(self, incoming: bytes) -> bytes:
        self._rx_buf.extend(incoming)
        responses = bytearray()

        if not self.state.detection_echoed and bytes(self._rx_buf).startswith(DETECTION_FRAME):
            del self._rx_buf[: len(DETECTION_FRAME)]
            self.state.detection_echoed = True
            responses.extend(DETECTION_FRAME)

        while len(self._rx_buf) >= 9:
            size = IAP2Packet.validate_header(bytes(self._rx_buf[:9]))
            if len(self._rx_buf) < size:
                break
            pkt = IAP2Packet.decode(bytes(self._rx_buf[:size]))
            del self._rx_buf[:size]
            responses.extend(self._handle_packet(pkt))

        return bytes(responses)

    def _next_seq(self) -> int:
        self._peer_seq = (self._peer_seq + 1) & 0xFF
        return self._peer_seq

    def _send_ctrl(self, msg: IAP2Message) -> bytes:
        return IAP2Packet(
            flags=IAP2Flags.ACK,
            sequence=self._next_seq(),
            acknowledgement=self._client_seq,
            session=1,
            payload=msg.encode(),
        ).encode()

    def _handle_packet(self, pkt: IAP2Packet) -> bytes:
        out = bytearray()
        if pkt.flags & IAP2Flags.RST:
            self.state.reset_received = True
            return b""

        if pkt.flags & IAP2Flags.SYN:
            self._client_seq = pkt.sequence
            syn_ack = IAP2Packet(
                flags=IAP2Flags.SYN | IAP2Flags.ACK,
                sequence=self._peer_seq,
                acknowledgement=pkt.sequence,
                session=0,
                payload=pkt.payload,
            )
            out.extend(syn_ack.encode())
            self.state.handshake_completed = True
            # Immediately ask for MFi certificate
            out.extend(self._send_ctrl(IAP2Message(MSG_REQ_AUTH_CERT)))
            return bytes(out)

        if pkt.payload:
            self._client_seq = pkt.sequence
            # Acknowledge receipt
            out.extend(
                IAP2Packet(
                    flags=IAP2Flags.ACK,
                    sequence=self._peer_seq,
                    acknowledgement=pkt.sequence,
                    session=0,
                    payload=b"",
                ).encode()
            )
            for msg in self._assembler.feed(pkt.payload):
                out.extend(self._handle_message(msg))

        return bytes(out)

    def _handle_message(self, msg: IAP2Message) -> bytes:
        params = IAP2Parameter.parse_all(msg.body)
        if msg.identifier == MSG_AUTH_CERT:
            cert_params = [p.data for p in params if p.identifier == 0]
            self._cert_blob = cert_params[0] if cert_params else b""
            challenge_body = IAP2Parameter(0, self._challenge).encode()
            return self._send_ctrl(IAP2Message(MSG_REQ_AUTH_CHALLENGE, challenge_body))

        if msg.identifier == MSG_AUTH_RESPONSE:
            sig_params = [p.data for p in params if p.identifier == 0]
            sig = sig_params[0] if sig_params else b""
            if self._cert_blob and self._cert_verifier(self._cert_blob, self._challenge, sig):
                self.state.authenticated = True
                return self._send_ctrl(IAP2Message(MSG_AUTH_SUCCEEDED)) + self._send_ctrl(
                    IAP2Message(MSG_START_IDENTIFICATION)
                )
            self.state.auth_failed = True
            return self._send_ctrl(IAP2Message(MSG_AUTH_FAILED))

        if msg.identifier == MSG_IDENTIFICATION_INFO:
            self.state.identified = True
            start_loc_body = (
                IAP2Parameter(1, b"").encode()
                + IAP2Parameter(2, b"").encode()
                + IAP2Parameter(0x8001, struct.pack(">I", 250)).encode()
                + IAP2Parameter(0x8002, struct.pack(">I", 250)).encode()
            )
            self.state.location_requested = True
            return self._send_ctrl(IAP2Message(MSG_IDENTIFICATION_ACCEPTED)) + self._send_ctrl(
                IAP2Message(MSG_START_LOCATION, start_loc_body)
            )

        if msg.identifier == MSG_LOCATION_INFO:
            for p in params:
                if p.identifier == 0:
                    text = p.data.rstrip(b"\x00").decode("utf-8", errors="replace")
                    self.state.received_nmea.append(text)
            return b""

        return b""
