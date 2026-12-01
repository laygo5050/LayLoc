// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors
// Derived in part from Reukix/Reloc (AGPL-3.0)

import Foundation

public enum IAP2LinkError: LocalizedError {
    case timeout(String)
    case protocolError(String)
    case linkReset

    public var errorDescription: String? {
        switch self {
        case .timeout(let msg): return msg
        case .protocolError(let msg): return msg
        case .linkReset: return "Peer reset the iAP2 link (RST)"
        }
    }
}

/// Abstract stream interface allowing both `LLStreamSocket` and in-memory loopback testing.
public protocol IAP2ByteStream: AnyObject {
    func writeBytes(_ data: Data, timeout: TimeInterval) throws
    func readExactBytes(_ length: Int, timeout: TimeInterval) throws -> Data?
    func closeStream()
}

extension LLStreamSocket: IAP2ByteStream {
    public func writeBytes(_ data: Data, timeout: TimeInterval) throws {
        try write(data, timeout: timeout)
    }

    public func readExactBytes(_ length: Int, timeout: TimeInterval) throws -> Data? {
        var timedOut: ObjCBool = false
        do {
            return try readExactLength(UInt(length), timeout: timeout, timedOut: &timedOut)
        } catch {
            if timedOut.boolValue {
                return nil
            }
            throw error
        }
    }

    public func closeStream() {
        close()
    }
}

/// Stop-and-wait iAP2 link-layer state machine.
public final class IAP2LinkSession {
    private let stream: IAP2ByteStream
    private let emit: (String, [String: Any]) -> Void
    private let shouldCancel: () -> Bool

    private var sequence: UInt8
    private var peerSequence: UInt8 = 0
    private let controlSession: UInt8 = 1
    private var maximumPacket: Int = 4096
    private var retransmitSeconds: TimeInterval = 2.0

    private var messageQueue: [LLIAP2Message] = []
    private let assembler = LLIAP2MessageBuffer()
    private var pendingHeader: Data?

    public init(
        stream: IAP2ByteStream,
        shouldCancel: @escaping () -> Bool = { false },
        emit: @escaping (String, [String: Any]) -> Void = { _, _ in }
    ) {
        self.stream = stream
        self.shouldCancel = shouldCancel
        self.emit = emit
        self.sequence = UInt8.random(in: 1...250)
    }

    public func close() {
        stream.closeStream()
    }

    public func sendReset() {
        let rst = LLIAP2Packet(
            flags: LLIAP2LinkFlags.RST.rawValue,
            sequence: sequence,
            acknowledgement: peerSequence,
            session: 0,
            payload: nil
        )
        try? stream.writeBytes(rst.encode(), timeout: 0.35)
    }

    private static var monotonicNow: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func readPacket(timeout: TimeInterval) throws -> LLIAP2Packet? {
        let deadline = Self.monotonicNow + max(timeout, 0.001)
        if pendingHeader == nil {
            pendingHeader = try stream.readExactBytes(9, timeout: timeout)
        }
        guard let header = pendingHeader else { return nil }
        var headerErr: NSError?
        let totalSize = LLIAP2Packet.validateHeaderData(header, error: &headerErr)
        if totalSize == 0 {
            pendingHeader = nil
            throw headerErr ?? IAP2LinkError.protocolError("Malformed iAP2 header")
        }
        if totalSize == 9 {
            pendingHeader = nil
            return try LLIAP2Packet.decode(from: header)
        }
        let remaining = max(deadline - Self.monotonicNow, 0.001)
        guard let rest = try stream.readExactBytes(Int(totalSize - 9), timeout: remaining) else {
            return nil
        }
        pendingHeader = nil
        var full = Data(capacity: Int(totalSize))
        full.append(header)
        full.append(rest)
        return try LLIAP2Packet.decode(from: full)
    }

    private func writePacket(_ packet: LLIAP2Packet, timeout: TimeInterval? = nil) throws {
        let encoded = packet.encode()
        guard encoded.count >= 9 else {
            throw IAP2LinkError.protocolError("iAP2 packet exceeds maximum frame length")
        }
        try stream.writeBytes(encoded, timeout: timeout ?? max(retransmitSeconds, 2.0))
    }

    public func handshake() throws {
        var offer = Data()
        offer.append(1) // version
        offer.append(1) // max outstanding packets
        offer.append(contentsOf: [0x10, 0x00]) // 4096 max packet
        offer.append(contentsOf: [0x07, 0xD0]) // 2000 ms retry
        offer.append(contentsOf: [0x00, 0x16]) // 22 ms cumAck
        offer.append(5) // max retrans
        offer.append(1) // max cumAck
        offer.append(contentsOf: [controlSession, 0x00, 0x02]) // session=1 Control v2

        let syn = LLIAP2Packet(
            flags: LLIAP2LinkFlags.SYN.rawValue,
            sequence: sequence,
            acknowledgement: 0,
            session: 0,
            payload: offer
        )

        var lastAckPacket: LLIAP2Packet?
        for _ in 0..<4 where !shouldCancel() {
            try writePacket(syn, timeout: 1.5)
            let deadline = Self.monotonicNow + 1.5
            while Self.monotonicNow < deadline && !shouldCancel() {
                let remaining = max(deadline - Self.monotonicNow, 0.05)
                if let pkt = try readPacket(timeout: min(0.5, remaining)) {
                    if (pkt.flags & LLIAP2LinkFlags.RST.rawValue) != 0 {
                        throw IAP2LinkError.linkReset
                    }
                    if (pkt.flags & (LLIAP2LinkFlags.SYN.rawValue | LLIAP2LinkFlags.ACK.rawValue)) ==
                        (LLIAP2LinkFlags.SYN.rawValue | LLIAP2LinkFlags.ACK.rawValue) {
                        lastAckPacket = pkt
                        break
                    }
                }
            }
            if lastAckPacket != nil { break }
        }

        guard let peerSynAck = lastAckPacket else {
            throw IAP2LinkError.timeout("iAP2 SYN handshake timed out")
        }

        peerSequence = peerSynAck.sequence
        if peerSynAck.payload.count >= 10 {
            let maxLen = Int(peerSynAck.payload[2]) << 8 | Int(peerSynAck.payload[3])
            if maxLen >= 128 && maxLen <= 65535 {
                maximumPacket = maxLen
            }
            let retryMs = Int(peerSynAck.payload[4]) << 8 | Int(peerSynAck.payload[5])
            if retryMs >= 200 {
                retransmitSeconds = Double(retryMs) / 1000.0
            }
        }

        let finalAck = LLIAP2Packet(
            flags: LLIAP2LinkFlags.ACK.rawValue,
            sequence: sequence,
            acknowledgement: peerSequence,
            session: 0,
            payload: nil
        )
        try writePacket(finalAck, timeout: 1.0)
        emit("link_ready", ["control_session": Int(controlSession), "max_packet": maximumPacket])
    }

    public func send(_ message: LLIAP2Message) throws {
        let encoded = message.encode()
        let maxPayload = max(64, maximumPacket - 10)
        var offset = 0
        while offset < encoded.count {
            let chunkLen = min(maxPayload, encoded.count - offset)
            let chunk = encoded.subdata(in: offset..<(offset + chunkLen))
            offset += chunkLen
            sequence &+= 1
            let dataPkt = LLIAP2Packet(
                flags: LLIAP2LinkFlags.ACK.rawValue,
                sequence: sequence,
                acknowledgement: peerSequence,
                session: controlSession,
                payload: chunk
            )
            try sendPacketWithRetry(dataPkt)
        }
    }

    public func sendBestEffort(_ message: LLIAP2Message, timeout: TimeInterval = 0.2) {
        let encoded = message.encode()
        sequence &+= 1
        let pkt = LLIAP2Packet(
            flags: LLIAP2LinkFlags.ACK.rawValue,
            sequence: sequence,
            acknowledgement: peerSequence,
            session: controlSession,
            payload: encoded
        )
        try? writePacket(pkt, timeout: timeout)
    }

    private func sendPacketWithRetry(_ packet: LLIAP2Packet) throws {
        for attempt in 0..<5 where !shouldCancel() {
            try writePacket(packet, timeout: retransmitSeconds)
            let deadline = Self.monotonicNow + retransmitSeconds
            while Self.monotonicNow < deadline && !shouldCancel() {
                if let incoming = try readPacket(timeout: min(0.35, max(0.02, deadline - Self.monotonicNow))) {
                    if (incoming.flags & LLIAP2LinkFlags.RST.rawValue) != 0 {
                        throw IAP2LinkError.linkReset
                    }
                    if !incoming.payload.isEmpty {
                        peerSequence = incoming.sequence
                        let msgs = try assembler.feed(incoming.payload)
                        messageQueue.append(contentsOf: msgs)
                        let ack = LLIAP2Packet(
                            flags: LLIAP2LinkFlags.ACK.rawValue,
                            sequence: sequence,
                            acknowledgement: peerSequence,
                            session: 0,
                            payload: nil
                        )
                        try? writePacket(ack, timeout: 0.5)
                    }
                    if (incoming.flags & LLIAP2LinkFlags.ACK.rawValue) != 0 && incoming.acknowledgement == packet.sequence {
                        return
                    }
                }
            }
            emit("iap2_retransmit", ["attempt": attempt + 1, "seq": Int(packet.sequence)])
        }
        throw IAP2LinkError.timeout("Timed out waiting for iAP2 ACK (seq \(packet.sequence))")
    }

    public func receive(timeout: TimeInterval) throws -> LLIAP2Message? {
        if !messageQueue.isEmpty {
            return messageQueue.removeFirst()
        }
        let deadline = Self.monotonicNow + max(timeout, 0.005)
        while Self.monotonicNow < deadline && !shouldCancel() {
            let rem = max(0.005, deadline - Self.monotonicNow)
            guard let pkt = try readPacket(timeout: rem) else {
                continue
            }
            if (pkt.flags & LLIAP2LinkFlags.RST.rawValue) != 0 {
                throw IAP2LinkError.linkReset
            }
            if !pkt.payload.isEmpty {
                peerSequence = pkt.sequence
                let msgs = try assembler.feed(pkt.payload)
                messageQueue.append(contentsOf: msgs)
                let ack = LLIAP2Packet(
                    flags: LLIAP2LinkFlags.ACK.rawValue,
                    sequence: sequence,
                    acknowledgement: peerSequence,
                    session: 0,
                    payload: nil
                )
                try? writePacket(ack, timeout: 0.5)
                if !messageQueue.isEmpty {
                    return messageQueue.removeFirst()
                }
            }
        }
        return nil
    }
}
