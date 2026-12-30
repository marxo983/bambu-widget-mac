import Foundation
import Darwin

struct DiscoveredPrinter: Equatable, Identifiable {
    let serial: String
    let host: String
    let name: String
    let model: String

    var id: String { return serial }

    /// Nombre comercial del modelo a partir del código que anuncia la impresora.
    var modelName: String {
        switch model.uppercased() {
        case "N2S": return "A1"
        case "N1": return "A1 mini"
        case "C11": return "P1P"
        case "C12": return "P1S"
        case "C13": return "X1E"
        case "BL-P001": return "X1 Carbon"
        case "BL-P002": return "X1"
        default: return ""
        }
    }

    var displayName: String {
        if !modelName.isEmpty {
            return "Bambu Lab \(modelName)"
        }
        return name.isEmpty ? "Impresora Bambu Lab" : name
    }
}

/// Encuentra impresoras Bambu Lab en la red local.
///
/// Cada impresora se anuncia cada pocos segundos con un aviso por UDP al
/// puerto 2021, que incluye su número de serie y su dirección IP. Aquí solo se
/// escucha durante unos segundos; nunca se deja el puerto ocupado, porque
/// Bambu Studio usa el mismo.
final class PrinterDiscovery {
    static let announcementPort: UInt16 = 2021
    static let deviceType = "urn:bambulab-com:device:3dprinter:1"

    private let queue: DispatchQueue
    private var source: DispatchSourceRead?
    private var stopItem: DispatchWorkItem?
    private var onFinish: ((Bool) -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    var isRunning: Bool {
        return source != nil
    }

    /// Escucha durante `duration` segundos. `onFound` puede repetirse para la misma impresora.
    /// `onFinish` recibe false si no se pudo abrir el puerto.
    func start(duration: TimeInterval, onFound: @escaping (DiscoveredPrinter) -> Void, onFinish: @escaping (Bool) -> Void) {
        // Si había otra búsqueda en marcha, se cierra avisando a quien la pidió.
        stop(notify: true)

        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else {
            onFinish(false)
            return
        }
        var enabled: Int32 = 1
        let optionLength = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &enabled, optionLength)
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEPORT, &enabled, optionLength)
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enabled, optionLength)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = PrinterDiscovery.announcementPort.bigEndian
        address.sin_addr = in_addr(s_addr: 0)
        let bound = withUnsafePointer(to: &address) { pointer -> Int32 in
            return pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                return bind(descriptor, generic, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(descriptor)
            onFinish(false)
            return
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)

        self.onFinish = onFinish
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 2048)
            while true {
                let count = recv(descriptor, &buffer, buffer.count, 0)
                if count <= 0 {
                    break
                }
                if let printer = PrinterDiscovery.parse(Array(buffer[0..<count])) {
                    onFound(printer)
                }
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        self.source = source

        // Un sondeo al grupo de Bambu: hace que macOS pida el permiso de red
        // local si aún no lo tiene, y algunas impresoras responden enseguida.
        PrinterDiscovery.sendProbe(from: descriptor)

        let item = DispatchWorkItem { [weak self] in
            self?.stop(notify: true)
        }
        stopItem = item
        queue.asyncAfter(deadline: .now() + duration, execute: item)
    }

    func stop() {
        stop(notify: true)
    }

    private func stop(notify: Bool) {
        stopItem?.cancel()
        stopItem = nil
        let wasRunning = source != nil
        source?.cancel()
        source = nil
        let callback = onFinish
        onFinish = nil
        if notify && wasRunning {
            callback?(true)
        }
    }

    private static func sendProbe(from descriptor: Int32) {
        let message = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1990\r\nMAN: \"ssdp:discover\"\r\nMX: 3\r\nST: \(deviceType)\r\n\r\n"
        let bytes = [UInt8](message.utf8)
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = UInt16(1990).bigEndian
        target.sin_addr = in_addr(s_addr: inet_addr("239.255.255.250"))
        _ = withUnsafePointer(to: &target) { pointer -> Int in
            return pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                return sendto(descriptor, bytes, bytes.count, 0, generic, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// Interpreta un aviso "NOTIFY" (o la respuesta a un sondeo) de una impresora Bambu.
    static func parse(_ packet: [UInt8]) -> DiscoveredPrinter? {
        let text = String(decoding: packet, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first, first.hasPrefix("NOTIFY ") || first.hasPrefix("HTTP/1.1 200") else {
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let type = headers["nt"] ?? headers["st"] ?? ""
        guard type == deviceType else { return nil }
        guard let serial = headers["usn"], !serial.isEmpty,
              let host = headers["location"], isIPv4(host) else {
            return nil
        }
        return DiscoveredPrinter(serial: serial,
                                 host: host,
                                 name: headers["devname.bambu.com"] ?? "",
                                 model: headers["devmodel.bambu.com"] ?? "")
    }

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard let value = Int(part), value >= 0, value <= 255, part.count <= 3 else { return false }
        }
        return true
    }
}
