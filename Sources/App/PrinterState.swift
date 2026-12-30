import Foundation

// Traduce los mensajes de estado de la impresora a lo que muestra el widget.
// La A1 manda primero un estado completo y después solo los campos que cambian,
// así que cada mensaje se combina con lo que ya se sabía.

struct FilamentTray: Equatable {
    var type: String?
    var color: String?
}

struct RawPrinterState: Equatable {
    var gcodeState: String?
    var percent: Int?
    var remainingMinutes: Int?
    var layer: Int?
    var totalLayers: Int?
    var subtaskName: String?
    var gcodeFile: String?
    var stage: Int?
    var printError: Int?
    var nozzleTemp: Double?
    var nozzleTarget: Double?
    var bedTemp: Double?
    var bedTarget: Double?
    /// Bandejas del AMS por índice global (unidad × 4 + bandeja).
    var trays: [Int: FilamentTray] = [:]
    var externalTray: FilamentTray?
    var activeTray: Int?
    var hasData = false

    /// Combina el contenido de "print" de un mensaje push_status.
    mutating func apply(_ print: [String: Any]) {
        hasData = true
        if let value = print["gcode_state"] as? String { gcodeState = value.uppercased() }
        if let value = JSONValue.int(print["mc_percent"]) { percent = value }
        if let value = JSONValue.int(print["mc_remaining_time"]) { remainingMinutes = value }
        if let value = JSONValue.int(print["layer_num"]) { layer = value }
        if let value = JSONValue.int(print["total_layer_num"]) { totalLayers = value }
        if let value = print["subtask_name"] as? String { subtaskName = value }
        if let value = print["gcode_file"] as? String { gcodeFile = value }
        if let value = JSONValue.int(print["stg_cur"]) { stage = value }
        if let value = JSONValue.int(print["print_error"]) { printError = value }

        if let value = JSONValue.double(print["nozzle_temper"]) { nozzleTemp = value }
        if let value = JSONValue.double(print["nozzle_target_temper"]) { nozzleTarget = value }
        if let value = JSONValue.double(print["bed_temper"]) { bedTemp = value }
        if let value = JSONValue.double(print["bed_target_temper"]) { bedTarget = value }

        // Firmware reciente: temperaturas empaquetadas (actual en los 16 bits bajos, objetivo en los altos).
        if let device = print["device"] as? [String: Any] {
            if let bed = device["bed"] as? [String: Any],
               let info = bed["info"] as? [String: Any],
               let packed = JSONValue.int(info["temp"]) {
                bedTemp = Double(packed & 0xFFFF)
                bedTarget = Double((packed >> 16) & 0xFFFF)
            }
            if let extruder = device["extruder"] as? [String: Any],
               let list = extruder["info"] as? [[String: Any]] {
                for entry in list {
                    if JSONValue.int(entry["id"]) == 0, let packed = JSONValue.int(entry["temp"]) {
                        nozzleTemp = Double(packed & 0xFFFF)
                        nozzleTarget = Double((packed >> 16) & 0xFFFF)
                    }
                }
            }
        }

        if let ams = print["ams"] as? [String: Any] {
            if let units = ams["ams"] as? [[String: Any]] {
                for unit in units {
                    let unitID = JSONValue.int(unit["id"]) ?? 0
                    guard let unitTrays = unit["tray"] as? [[String: Any]] else { continue }
                    for tray in unitTrays {
                        guard let trayID = JSONValue.int(tray["id"]) else { continue }
                        let index = unitID * 4 + trayID
                        if let parsed = RawPrinterState.parseTray(tray) {
                            trays[index] = parsed
                        } else if tray.count == 1 {
                            // Solo trae "id": la bandeja está vacía.
                            trays[index] = nil
                        }
                    }
                }
            }
            if let now = JSONValue.int(ams["tray_now"]) { activeTray = now }
        }
        if let external = print["vt_tray"] as? [String: Any], let parsed = RawPrinterState.parseTray(external) {
            externalTray = parsed
        }
        if let slots = print["vir_slot"] as? [[String: Any]] {
            for slot in slots where JSONValue.int(slot["id"]) == 254 || JSONValue.int(slot["id"]) == 255 {
                if let parsed = RawPrinterState.parseTray(slot) {
                    externalTray = parsed
                }
            }
        }
    }

    private static func parseTray(_ tray: [String: Any]) -> FilamentTray? {
        let type = (tray["tray_type"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var color: String? = nil
        if let raw = tray["tray_color"] as? String, raw.count >= 6 {
            // Viene como RRGGBBAA; con alfa 00 la impresora no conoce el color.
            let transparent = raw.count >= 8 && raw.hasSuffix("00")
            if !transparent {
                color = String(raw.prefix(6)).uppercased()
            }
        }
        if type == nil && color == nil {
            return nil
        }
        return FilamentTray(type: type, color: color)
    }

    /// Filamento que está alimentando la boquilla en este momento.
    var activeFilament: FilamentTray? {
        guard let active = activeTray else { return nil }
        if active == 255 { return nil }
        if active == 254 { return externalTray }
        return trays[active]
    }

    // MARK: Estado para el widget

    var phase: PrintPhase {
        switch gcodeState ?? "" {
        case "RUNNING": return .printing
        case "PREPARE", "SLICING", "INIT": return .preparing
        case "PAUSE": return .paused
        case "FINISH": return .finished
        case "FAILED": return .failed
        case "IDLE": return .idle
        default: return hasData ? .idle : .offline
        }
    }

    func makeSnapshot(name: String, photosEnabled: Bool, now: Date) -> PrinterSnapshot {
        var s = PrinterSnapshot()
        let phase = self.phase
        s.printerName = name
        s.phase = phase
        s.photosEnabled = photosEnabled
        s.updatedAt = now

        let job = RawPrinterState.cleanJobName(subtaskName) ?? RawPrinterState.cleanJobName(gcodeFile)
        if phase != .idle {
            s.jobName = job
        }

        switch phase {
        case .preparing:
            // Mientras prepara, la impresora sigue informando el porcentaje del trabajo anterior.
            s.percent = 0
            s.stage = StageText.text(for: stage)
        case .printing:
            s.percent = min(max(percent ?? 0, 0), 100)
            s.remainingMinutes = remainingMinutes
            if let stage = stage, stage != 0 {
                s.stage = StageText.text(for: stage)
            }
        case .paused:
            s.percent = min(max(percent ?? 0, 0), 100)
            s.remainingMinutes = remainingMinutes
            s.stage = StageText.text(for: stage)
        case .finished:
            s.percent = 100
        case .failed:
            s.percent = min(max(percent ?? 0, 0), 100)
            s.detail = RawPrinterState.failureText(printError)
        default:
            s.percent = 0
        }

        if phase.isActive, let total = totalLayers, total > 0 {
            s.layer = min(max(layer ?? 0, 0), total)
            s.totalLayers = total
        }

        s.nozzleTemp = nozzleTemp.map { Int($0.rounded()) }
        s.nozzleTarget = nozzleTarget.map { Int($0.rounded()) }
        s.bedTemp = bedTemp.map { Int($0.rounded()) }
        s.bedTarget = bedTarget.map { Int($0.rounded()) }

        if phase.isActive || phase == .finished, let filament = activeFilament {
            s.filamentType = filament.type
            s.filamentColor = filament.color
        }
        return s
    }

    static func cleanJobName(_ raw: String?) -> String? {
        guard var name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        if let slash = name.lastIndex(of: "/") {
            name = String(name[name.index(after: slash)...])
        }
        for suffix in [".gcode.3mf", ".3mf", ".gcode"] {
            if name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
                break
            }
        }
        name = name.replacingOccurrences(of: "_", with: " ")
        return name.isEmpty ? nil : name
    }

    static func failureText(_ code: Int?) -> String {
        // 0x0300400C: la impresión se canceló desde la pantalla o la app.
        if code == 0x0300400C {
            return "Impresión cancelada"
        }
        return "La impresión se detuvo"
    }
}

/// Nombres en español de los pasos que informa la impresora (campo stg_cur).
enum StageText {
    static func text(for stage: Int?) -> String? {
        guard let stage = stage else { return nil }
        return table[stage]
    }

    private static let table: [Int: String] = [
        1: "Nivelando la cama",
        2: "Calentando la cama",
        3: "Calibrando la vibración",
        4: "Cambiando el filamento",
        5: "Pausa programada",
        6: "Sin filamento",
        7: "Calentando la boquilla",
        8: "Calibrando la extrusión",
        9: "Revisando la cama",
        10: "Revisando la primera capa",
        11: "Identificando la placa",
        13: "Buscando el origen",
        14: "Limpiando la boquilla",
        15: "Revisando la temperatura",
        16: "Pausada por ti",
        17: "Se soltó la cubierta frontal",
        19: "Calibrando el flujo",
        20: "Fallo de temperatura en la boquilla",
        21: "Fallo de temperatura en la cama",
        22: "Retirando el filamento",
        23: "Pausada: paso perdido",
        24: "Cargando el filamento",
        25: "Calibrando el ruido del motor",
        26: "Se desconectó el AMS",
        27: "Ventilador demasiado lento",
        30: "Pausada por el archivo",
        32: "Filamento pegado a la boquilla",
        33: "Error del cortador",
        34: "Error en la primera capa",
        35: "Boquilla obstruida",
        40: "Nivelando la cama",
        47: "Nivelando la cama",
        48: "Nivelando la cama",
        50: "Enfriando la cama",
        51: "Imprimiendo líneas de calibración",
        52: "Revisando el material",
        54: "Esperando la temperatura de la cama",
        64: "Preparando la boquilla",
        69: "Enfriando la boquilla",
        76: "Purgando antes de imprimir",
        77: "Preparando el AMS"
    ]
}

/// Lectura tolerante de números en JSON: la impresora mezcla enteros, decimales y texto.
enum JSONValue {
    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let text = value as? String {
            return Double(text.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if let parsed = Int(trimmed) {
                return parsed
            }
            if let parsed = Double(trimmed) {
                return Int(parsed)
            }
        }
        return nil
    }
}
