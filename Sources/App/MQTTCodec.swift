import Foundation

// Lo mínimo de MQTT 3.1.1 que hace falta para escuchar a la impresora:
// CONNECT, SUBSCRIBE, PUBLISH (QoS 0) y PING.

enum MQTTPacket: Equatable {
    case connack(returnCode: UInt8)
    case publish(topic: String, payload: Data, packetID: UInt16?)
    case suback
    case pingresp
    case other(type: UInt8)
}

enum MQTTCodecError: Error {
    case malformed
    case tooLarge
}

enum MQTTEncoder {
    static func connect(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
        var body: [UInt8] = []
        body += string("MQTT")
        body.append(0x04)                       // nivel de protocolo 3.1.1
        body.append(0xC2)                       // usuario + contraseña + sesión limpia
        body += uint16(keepAlive)
        body += string(clientID)
        body += string(username)
        body += string(password)
        return packet(header: 0x10, body: body)
    }

    static func subscribe(topic: String, packetID: UInt16) -> Data {
        var body: [UInt8] = []
        body += uint16(packetID)
        body += string(topic)
        body.append(0x00)                       // QoS 0
        return packet(header: 0x82, body: body)
    }

    static func publish(topic: String, payload: Data) -> Data {
        var body: [UInt8] = []
        body += string(topic)
        body += [UInt8](payload)
        return packet(header: 0x30, body: body)
    }

    static func puback(packetID: UInt16) -> Data {
        return packet(header: 0x40, body: uint16(packetID))
    }

    static func pingreq() -> Data {
        return Data([0xC0, 0x00])
    }

    static func disconnect() -> Data {
        return Data([0xE0, 0x00])
    }

    private static func packet(header: UInt8, body: [UInt8]) -> Data {
        var bytes: [UInt8] = [header]
        bytes += remainingLength(body.count)
        bytes += body
        return Data(bytes)
    }

    static func remainingLength(_ length: Int) -> [UInt8] {
        var value = length
        var bytes: [UInt8] = []
        repeat {
            var digit = UInt8(value % 128)
            value /= 128
            if value > 0 {
                digit |= 0x80
            }
            bytes.append(digit)
        } while value > 0
        return bytes
    }

    private static func uint16(_ value: UInt16) -> [UInt8] {
        return [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static func string(_ text: String) -> [UInt8] {
        let utf8 = [UInt8](text.utf8)
        return uint16(UInt16(min(utf8.count, 65535))) + utf8.prefix(65535)
    }
}

/// Reconstruye paquetes MQTT a partir de los trozos que entrega la red.
struct MQTTDecoder {
    static let maxPacketSize = 4 * 1024 * 1024
    private var buffer: [UInt8] = []

    mutating func feed(_ data: Data) throws -> [MQTTPacket] {
        buffer.append(contentsOf: data)
        var packets: [MQTTPacket] = []

        while buffer.count >= 2 {
            // Longitud restante: de 1 a 4 bytes, 7 bits cada uno.
            var length = 0
            var multiplier = 1
            var headerSize = 1
            var complete = false
            for position in 1...4 {
                if position >= buffer.count {
                    break
                }
                let byte = Int(buffer[position])
                length += (byte & 0x7F) * multiplier
                multiplier *= 128
                headerSize = position + 1
                if byte & 0x80 == 0 {
                    complete = true
                    break
                }
                if position == 4 {
                    throw MQTTCodecError.malformed
                }
            }
            if !complete {
                break
            }
            if length > MQTTDecoder.maxPacketSize {
                throw MQTTCodecError.tooLarge
            }
            let total = headerSize + length
            if buffer.count < total {
                break
            }
            let header = buffer[0]
            let body = Array(buffer[headerSize..<total])
            buffer.removeFirst(total)
            packets.append(try MQTTDecoder.parse(header: header, body: body))
        }
        return packets
    }

    private static func parse(header: UInt8, body: [UInt8]) throws -> MQTTPacket {
        let type = header >> 4
        switch type {
        case 2:
            guard body.count >= 2 else { throw MQTTCodecError.malformed }
            return .connack(returnCode: body[1])
        case 3:
            let qos = (header >> 1) & 0x03
            guard body.count >= 2 else { throw MQTTCodecError.malformed }
            let topicLength = Int(body[0]) << 8 | Int(body[1])
            var offset = 2 + topicLength
            guard body.count >= offset else { throw MQTTCodecError.malformed }
            let topic = String(decoding: body[2..<offset], as: UTF8.self)
            var packetID: UInt16? = nil
            if qos > 0 {
                guard body.count >= offset + 2 else { throw MQTTCodecError.malformed }
                packetID = UInt16(body[offset]) << 8 | UInt16(body[offset + 1])
                offset += 2
            }
            return .publish(topic: topic, payload: Data(body[offset...]), packetID: packetID)
        case 9:
            return .suback
        case 13:
            return .pingresp
        default:
            return .other(type: type)
        }
    }
}
