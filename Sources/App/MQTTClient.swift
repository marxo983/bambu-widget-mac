import Foundation
import Network

/// Cliente MQTT sobre TLS, solo para escuchar. Todo ocurre en la cola que recibe.
final class MQTTClient {
    enum Event {
        /// La impresora aceptó el usuario y el código de acceso.
        case connected
        case message(topic: String, payload: Data)
        /// La impresora rechazó el inicio de sesión (código de CONNACK distinto de 0).
        case refused(code: UInt8)
        /// La conexión terminó; el texto explica por qué.
        case closed(reason: String)
    }

    private let host: String
    private let port: UInt16
    private let username: String
    private let password: String
    private let clientID: String
    private let keepAlive: UInt16 = 60
    private let tlsOptions: NWProtocolTLS.Options
    private let queue: DispatchQueue

    private var connection: NWConnection?
    private var decoder = MQTTDecoder()
    private var timer: DispatchSourceTimer?
    private var startedAt = Date()
    private var lastReceived = Date()
    private var lastSent = Date()
    private var acknowledged = false
    private var finished = false
    private var nextPacketID: UInt16 = 1

    var onEvent: ((Event) -> Void)?

    init(host: String, port: UInt16, username: String, password: String, tlsOptions: NWProtocolTLS.Options, queue: DispatchQueue) {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.clientID = "capa-" + String(UUID().uuidString.prefix(8)).lowercased()
        self.tlsOptions = tlsOptions
        self.queue = queue
    }

    func start() {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            finish("Puerto no válido")
            return
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.noDelay = true
        let parameters = NWParameters(tls: tlsOptions, tcp: tcp)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        self.connection = connection
        startedAt = Date()
        lastReceived = Date()

        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state)
        }
        connection.start(queue: queue)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    func subscribe(_ topic: String) {
        let id = nextPacketID
        nextPacketID = nextPacketID == UInt16.max ? 1 : nextPacketID + 1
        send(MQTTEncoder.subscribe(topic: topic, packetID: id))
    }

    func publish(topic: String, payload: Data) {
        send(MQTTEncoder.publish(topic: topic, payload: payload))
    }

    /// Cierra sin avisar a nadie (el dueño ya sabe que la está cerrando).
    func stop() {
        guard !finished else { return }
        finished = true
        if acknowledged {
            connection?.send(content: MQTTEncoder.disconnect(), completion: .idempotent)
        }
        teardown()
    }

    // MARK: Interno

    private func handle(_ state: NWConnection.State) {
        guard !finished else { return }
        switch state {
        case .ready:
            send(MQTTEncoder.connect(clientID: clientID, username: username, password: password, keepAlive: keepAlive))
            receive()
        case .waiting(let error):
            // Sin ruta hacia la impresora (apagada, otra red o falta el permiso de red local).
            finish(MQTTClient.describe(error))
        case .failed(let error):
            finish(MQTTClient.describe(error))
        default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.finished else { return }
            if let data = data, !data.isEmpty {
                self.lastReceived = Date()
                do {
                    let packets = try self.decoder.feed(data)
                    for packet in packets {
                        self.handle(packet)
                        if self.finished { return }
                    }
                } catch {
                    self.finish("La impresora envió datos que no entiendo")
                    return
                }
            }
            if let error = error {
                self.finish(MQTTClient.describe(error))
                return
            }
            if isComplete {
                self.finish(self.acknowledged ? "La impresora cerró la conexión" : "La impresora rechazó la conexión")
                return
            }
            self.receive()
        }
    }

    private func handle(_ packet: MQTTPacket) {
        switch packet {
        case .connack(let code):
            if code == 0 {
                acknowledged = true
                onEvent?(.connected)
            } else {
                finished = true
                teardown()
                onEvent?(.refused(code: code))
            }
        case .publish(let topic, let payload, let packetID):
            if let id = packetID {
                send(MQTTEncoder.puback(packetID: id))
            }
            onEvent?(.message(topic: topic, payload: payload))
        case .suback, .pingresp, .other:
            break
        }
    }

    private func tick() {
        guard !finished else { return }
        let now = Date()
        if !acknowledged {
            if now.timeIntervalSince(startedAt) > 20 {
                finish("La impresora no respondió a tiempo")
            }
            return
        }
        if now.timeIntervalSince(lastReceived) > Double(keepAlive) * 1.5 {
            finish("Se perdió la conexión con la impresora")
            return
        }
        // El broker corta si no recibe nada nuestro durante 1,5 veces el keep-alive.
        if now.timeIntervalSince(lastSent) >= Double(keepAlive) / 2 {
            send(MQTTEncoder.pingreq())
        }
    }

    private func send(_ data: Data) {
        lastSent = Date()
        connection?.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error = error {
                self?.finish(MQTTClient.describe(error))
            }
        })
    }

    private func finish(_ reason: String) {
        guard !finished else { return }
        finished = true
        teardown()
        onEvent?(.closed(reason: reason))
    }

    private func teardown() {
        timer?.cancel()
        timer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED:
                return "La impresora rechazó la conexión"
            case .ETIMEDOUT, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN, .ENETDOWN:
                return "No encuentro la impresora en la red"
            case .ECONNRESET, .ENOTCONN, .EPIPE:
                return "Se cortó la conexión con la impresora"
            case .ECANCELED:
                return "Conexión cancelada"
            default:
                return "Error de red (\(code.rawValue))"
            }
        case .tls(let status):
            return "No pude establecer una conexión segura (\(status))"
        case .dns:
            return "No pude resolver la dirección de la impresora"
        default:
            return "Error de red"
        }
    }
}
