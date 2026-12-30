import Foundation
import Network

/// Trae una sola foto de la cámara de la impresora (series A1 y P1).
///
/// La impresora atiende en el puerto 6000 con TLS: se envía un paquete de
/// autenticación de 80 bytes y responde con cuadros JPEG, cada uno precedido
/// por una cabecera de 16 bytes cuyo primer entero es el tamaño de la imagen.
final class CameraClient {
    enum CameraError: Error {
        case unreachable(String)
        case rejected
        case timeout
        case invalidImage
    }

    static let port: UInt16 = 6000
    private static let maxFrameSize = 8 * 1024 * 1024

    private let queue: DispatchQueue
    private let connection: NWConnection
    private let accessCode: String
    private var buffer: [UInt8] = []
    private var finished = false
    private var completion: ((Result<Data, CameraError>) -> Void)?
    private var timeout: DispatchWorkItem?

    private init(host: String, accessCode: String, tlsOptions: NWProtocolTLS.Options, queue: DispatchQueue) {
        self.queue = queue
        self.accessCode = accessCode
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: tlsOptions, tcp: tcp)
        let port = NWEndpoint.Port(rawValue: CameraClient.port) ?? NWEndpoint.Port.any
        self.connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
    }

    /// Conecta, espera un cuadro completo y cierra. `completion` se llama una sola vez en `queue`.
    static func capture(host: String,
                        accessCode: String,
                        tlsOptions: NWProtocolTLS.Options,
                        queue: DispatchQueue,
                        timeout seconds: TimeInterval = 20,
                        completion: @escaping (Result<Data, CameraError>) -> Void) {
        let client = CameraClient(host: host, accessCode: accessCode, tlsOptions: tlsOptions, queue: queue)
        client.completion = completion
        client.start(timeout: seconds)
    }

    private func start(timeout seconds: TimeInterval) {
        // El cliente se mantiene vivo a sí mismo hasta terminar: los manejadores lo capturan.
        connection.stateUpdateHandler = { state in
            self.handle(state)
        }
        let item = DispatchWorkItem {
            self.finish(.failure(.timeout))
        }
        timeout = item
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
        connection.start(queue: queue)
    }

    private func handle(_ state: NWConnection.State) {
        guard !finished else { return }
        switch state {
        case .ready:
            connection.send(content: CameraClient.authPacket(accessCode: accessCode), completion: .contentProcessed { error in
                if error != nil {
                    self.finish(.failure(.unreachable("No pude enviar la autenticación a la cámara")))
                }
            })
            receive()
        case .waiting(let error):
            finish(.failure(.unreachable(MQTTClient.describe(error))))
        case .failed(let error):
            finish(.failure(.unreachable(MQTTClient.describe(error))))
        default:
            break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
            guard !self.finished else { return }
            if let data = data, !data.isEmpty {
                self.buffer.append(contentsOf: data)
                if self.consume() {
                    return
                }
            }
            if error != nil || isComplete {
                // Si la impresora cierra sin mandar nada, el código de acceso no es el correcto.
                self.finish(.failure(self.buffer.isEmpty ? .rejected : .invalidImage))
                return
            }
            self.receive()
        }
    }

    /// Devuelve true cuando ya se entregó un resultado.
    private func consume() -> Bool {
        guard buffer.count >= 16 else { return false }
        // Tamaño de la imagen: los tres primeros bytes, little-endian.
        let size = Int(buffer[0]) | Int(buffer[1]) << 8 | Int(buffer[2]) << 16
        guard size > 4, size <= CameraClient.maxFrameSize else {
            finish(.failure(.invalidImage))
            return true
        }
        guard buffer.count >= 16 + size else { return false }
        let frame = Array(buffer[16..<(16 + size)])
        let startsAsJPEG = frame[0] == 0xFF && frame[1] == 0xD8
        let endsAsJPEG = frame[size - 2] == 0xFF && frame[size - 1] == 0xD9
        if startsAsJPEG && endsAsJPEG {
            finish(.success(Data(frame)))
        } else {
            finish(.failure(.invalidImage))
        }
        return true
    }

    private func finish(_ result: Result<Data, CameraError>) {
        guard !finished else { return }
        finished = true
        timeout?.cancel()
        timeout = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        let callback = completion
        completion = nil
        callback?(result)
    }

    /// 0x40, 0x3000, 0, 0 (enteros de 32 bits, little-endian) + usuario y código en campos de 32 bytes.
    static func authPacket(accessCode: String) -> Data {
        var bytes: [UInt8] = []
        bytes += littleEndian(0x40)
        bytes += littleEndian(0x3000)
        bytes += littleEndian(0)
        bytes += littleEndian(0)
        bytes += field("bblp")
        bytes += field(accessCode)
        return Data(bytes)
    }

    private static func littleEndian(_ value: UInt32) -> [UInt8] {
        return [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    private static func field(_ text: String) -> [UInt8] {
        var bytes = Array(text.utf8.prefix(32))
        while bytes.count < 32 {
            bytes.append(0)
        }
        return bytes
    }
}
