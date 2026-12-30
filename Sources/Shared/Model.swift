import Foundation

/// Estado general de la impresora, tal como lo entiende el widget.
enum PrintPhase: String, Codable {
    case unconfigured
    case offline
    case idle
    case preparing
    case printing
    case paused
    case finished
    case failed

    /// Hay un trabajo en curso (aunque esté en pausa).
    var isActive: Bool {
        return self == .preparing || self == .printing || self == .paused
    }
}

/// Foto fija del estado de la impresora. La app la escribe en disco y el widget la lee.
struct PrinterSnapshot: Codable, Equatable {
    var printerName: String = "Impresora 3D"
    var phase: PrintPhase = .unconfigured
    /// Actividad concreta ("Nivelando la cama"); nil cuando simplemente imprime.
    var stage: String? = nil
    var jobName: String? = nil
    var percent: Int = 0
    /// Minutos restantes en el momento `updatedAt`.
    var remainingMinutes: Int? = nil
    var layer: Int? = nil
    var totalLayers: Int? = nil
    var nozzleTemp: Int? = nil
    var nozzleTarget: Int? = nil
    var bedTemp: Int? = nil
    var bedTarget: Int? = nil
    var filamentType: String? = nil
    /// Color del filamento activo como RRGGBB.
    var filamentColor: String? = nil
    /// Explicación breve para estados de error o sin conexión.
    var detail: String? = nil
    /// Momento del último dato recibido de la impresora.
    var updatedAt: Date = Date()
    var finishedAt: Date? = nil
    var photoTakenAt: Date? = nil
    var photosEnabled: Bool = true

    /// Datos de ejemplo para la galería de widgets y la vista previa.
    static var sample: PrinterSnapshot {
        var s = PrinterSnapshot()
        s.printerName = "A1"
        s.phase = .printing
        s.jobName = "Maceta geométrica"
        s.percent = 62
        s.remainingMinutes = 72
        s.layer = 84
        s.totalLayers = 180
        s.nozzleTemp = 220
        s.nozzleTarget = 220
        s.bedTemp = 65
        s.bedTarget = 65
        s.filamentType = "PLA"
        s.filamentColor = "8FD6B4"
        s.updatedAt = Date()
        return s
    }

    /// Igualdad que ignora la marca de tiempo: sirve para saber si algo visible cambió.
    func sameContent(as other: PrinterSnapshot) -> Bool {
        var a = self
        var b = other
        a.updatedAt = Date(timeIntervalSince1970: 0)
        b.updatedAt = Date(timeIntervalSince1970: 0)
        return a == b
    }
}

/// Códigos JSON compartidos por la app y el widget.
enum SnapshotCoding {
    static func encode(_ snapshot: PrinterSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    static func decode(_ data: Data) throws -> PrinterSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(PrinterSnapshot.self, from: data)
    }
}
