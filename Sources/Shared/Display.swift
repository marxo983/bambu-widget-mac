import Foundation

/// Lo que se muestra en grande dentro del widget.
enum Headline: Equatable {
    case percent(Int)
    /// Palabra corta en tamaño grande ("Lista").
    case word(String)
    /// Frase algo más larga, en tamaño medio ("Calentando la cama").
    case phrase(String)
    /// Símbolo de SF Symbols.
    case symbol(String)
}

/// Tono de color del estado.
enum Tone: String, Equatable {
    case active
    case attention
    case problem
    case neutral
}

struct StatItem: Equatable, Identifiable {
    let label: String
    let value: String
    var swatch: String? = nil
    var id: String { return label }
}

/// Todo el texto del widget ya resuelto para un instante concreto.
struct WidgetDisplay: Equatable {
    var phase: PrintPhase
    var tone: Tone
    var statusLabel: String
    var headline: Headline
    /// Avance de 0 a 1; nil cuando no corresponde mostrar barra.
    var fraction: Double?
    var primary: String?
    var secondary: String?
    var jobName: String?
    var stats: [StatItem]
    var photoCaption: String?
    var showsPhoto: Bool
}

extension WidgetDisplay {
    /// Pasado este tiempo sin datos nuevos, un trabajo en curso se considera desactualizado.
    static let staleAfter: TimeInterval = 20 * 60

    init(snapshot: PrinterSnapshot?, now: Date, note: String? = nil) {
        guard let s = snapshot, s.phase != .unconfigured else {
            self.init(phase: .unconfigured,
                      tone: .neutral,
                      statusLabel: "CAPA",
                      headline: .symbol("square.stack.3d.up"),
                      fraction: nil,
                      primary: note ?? "Abre Capa para conectar tu impresora",
                      secondary: nil,
                      jobName: nil,
                      stats: [],
                      photoCaption: nil,
                      showsPhoto: false)
            return
        }

        let stats = WidgetDisplay.makeStats(s)
        let caption = s.photoTakenAt.map { Fmt.clock($0) }
        let age = now.timeIntervalSince(s.updatedAt)
        let temps = WidgetDisplay.temperatureLine(s)
        let progress = Double(min(max(s.percent, 0), 100)) / 100.0

        // Trabajo en curso sin datos recientes: la app no está actualizando.
        if s.phase.isActive && age > WidgetDisplay.staleAfter {
            self.init(phase: s.phase,
                      tone: .neutral,
                      statusLabel: "SIN DATOS",
                      headline: .percent(s.percent),
                      fraction: progress,
                      primary: "Sin datos desde \(Fmt.definite(for: s.updatedAt)) \(Fmt.clock(s.updatedAt))",
                      secondary: "Abre Capa para reconectar",
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)
            return
        }

        switch s.phase {
        case .unconfigured:
            // Ya resuelto arriba; se repite para que el switch sea exhaustivo.
            self.init(phase: .unconfigured, tone: .neutral, statusLabel: "CAPA",
                      headline: .symbol("square.stack.3d.up"), fraction: nil,
                      primary: "Abre Capa para conectar tu impresora", secondary: nil,
                      jobName: nil, stats: [], photoCaption: nil, showsPhoto: false)

        case .offline:
            self.init(phase: .offline,
                      tone: .neutral,
                      statusLabel: "SIN CONEXIÓN",
                      headline: .symbol("wifi.slash"),
                      fraction: nil,
                      primary: s.detail ?? "No encuentro la impresora",
                      secondary: s.updatedAt.timeIntervalSince1970 > 1_000_000 ? "Último dato \(Fmt.moment(s.updatedAt, now: now))" : nil,
                      jobName: s.jobName,
                      stats: [],
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .idle:
            self.init(phase: .idle,
                      tone: .neutral,
                      statusLabel: "EN REPOSO",
                      headline: .word("Lista"),
                      fraction: nil,
                      primary: "Sin trabajo en curso",
                      secondary: temps,
                      jobName: nil,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .preparing:
            self.init(phase: .preparing,
                      tone: .active,
                      statusLabel: "PREPARANDO",
                      headline: .phrase(s.stage ?? "Preparando la impresión"),
                      fraction: nil,
                      primary: s.jobName,
                      secondary: temps,
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .printing:
            let projection = WidgetDisplay.project(s, now: now)
            var primary: String? = nil
            var secondary: String? = nil
            if let stage = s.stage {
                primary = stage
                if let remaining = projection.remaining {
                    secondary = Fmt.remaining(remaining)
                }
            } else if let remaining = projection.remaining {
                if remaining < 1 {
                    primary = "Terminando…"
                } else {
                    primary = Fmt.remaining(remaining)
                    let end = now.addingTimeInterval(remaining * 60)
                    secondary = "Termina \(Fmt.moment(end, now: now))"
                }
            } else {
                primary = "Imprimiendo"
            }
            self.init(phase: .printing,
                      tone: .active,
                      statusLabel: "IMPRIMIENDO",
                      headline: .percent(projection.percent),
                      fraction: Double(projection.percent) / 100.0,
                      primary: primary,
                      secondary: secondary,
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .paused:
            var secondary: String? = nil
            if let layer = s.layer, let total = s.totalLayers, total > 0 {
                secondary = "Capa \(layer) de \(total)"
            }
            self.init(phase: .paused,
                      tone: .attention,
                      statusLabel: "EN PAUSA",
                      headline: .percent(s.percent),
                      fraction: progress,
                      primary: s.stage ?? "Impresión en pausa",
                      secondary: secondary,
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .finished:
            var secondary: String? = nil
            if let finished = s.finishedAt {
                secondary = "Terminó \(Fmt.moment(finished, now: now))"
            }
            self.init(phase: .finished,
                      tone: .active,
                      statusLabel: "TERMINADA",
                      headline: .percent(100),
                      fraction: 1,
                      primary: s.jobName ?? "Impresión lista",
                      secondary: secondary,
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)

        case .failed:
            var secondary: String? = nil
            if let finished = s.finishedAt {
                secondary = Fmt.moment(finished, now: now).capitalizedFirst
            }
            self.init(phase: .failed,
                      tone: .problem,
                      statusLabel: "DETENIDA",
                      headline: .percent(s.percent),
                      fraction: progress,
                      primary: s.detail ?? "La impresión se detuvo",
                      secondary: secondary,
                      jobName: s.jobName,
                      stats: stats,
                      photoCaption: caption,
                      showsPhoto: s.photosEnabled)
        }
    }

    /// Avance estimado entre un dato real y el siguiente, para que la cuenta
    /// regresiva del widget siga corriendo sin tener que recargarlo.
    static func project(_ s: PrinterSnapshot, now: Date) -> (percent: Int, remaining: Double?) {
        let base = min(max(s.percent, 0), 100)
        guard let total = s.remainingMinutes else {
            return (base, nil)
        }
        let elapsed = max(0, now.timeIntervalSince(s.updatedAt)) / 60.0
        let remaining = max(0, Double(total) - elapsed)
        // Durante un paso intermedio (cambio de filamento, calibración) no se extrapola.
        guard total > 0, s.stage == nil, base < 99 else {
            return (base, s.stage == nil ? remaining : Double(total))
        }
        let advanced = min(1.0, elapsed / Double(total))
        let estimate = Double(base) + Double(100 - base) * advanced
        let percent = max(base, min(99, Int(estimate.rounded(.down))))
        return (percent, remaining)
    }

    static func makeStats(_ s: PrinterSnapshot) -> [StatItem] {
        var items: [StatItem] = []
        if let layer = s.layer, let total = s.totalLayers, total > 0 {
            items.append(StatItem(label: "Capa", value: "\(layer) / \(total)"))
        }
        if let nozzle = s.nozzleTemp {
            items.append(StatItem(label: "Boquilla", value: "\(nozzle)°"))
        }
        if let bed = s.bedTemp {
            items.append(StatItem(label: "Cama", value: "\(bed)°"))
        }
        if let type = s.filamentType, !type.isEmpty {
            items.append(StatItem(label: "Filamento", value: type, swatch: s.filamentColor))
        }
        return items
    }

    static func temperatureLine(_ s: PrinterSnapshot) -> String? {
        var parts: [String] = []
        if let nozzle = s.nozzleTemp { parts.append("Boquilla \(nozzle)°") }
        if let bed = s.bedTemp { parts.append("Cama \(bed)°") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Formato de tiempos y duraciones en español.
enum Fmt {
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es")
        formatter.dateFormat = "EEE d"
        return formatter
    }()

    /// Hora corta según la configuración del sistema: "14:32" o "2:32 p. m.".
    static func clock(_ date: Date) -> String {
        return clockFormatter.string(from: date)
    }

    /// "la" para la una, "las" para el resto.
    static func definite(for date: Date) -> String {
        let text = clock(date)
        let digits = text.prefix(while: { $0.isNumber })
        return Int(digits) == 1 ? "la" : "las"
    }

    /// "a la" para la una, "a las" para el resto.
    static func article(for date: Date) -> String {
        return "a " + definite(for: date)
    }

    /// "a las 14:32", "mañana a las 2:10", "ayer a las 22:05", "el vie 1 a las 9:00".
    static func moment(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let time = "\(article(for: date)) \(clock(date))"
        if calendar.isDate(date, inSameDayAs: now) {
            return time
        }
        let startNow = calendar.startOfDay(for: now)
        let startDate = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startNow, to: startDate).day ?? 0
        if days == 1 { return "mañana \(time)" }
        if days == -1 { return "ayer \(time)" }
        return "el \(weekdayFormatter.string(from: date)) \(time)"
    }

    /// "45 min", "1 h 12 min", "2 h", "1 d 3 h".
    static func duration(_ minutes: Double) -> String {
        let total = max(1, Int(minutes.rounded(.up)))
        if total < 60 {
            return "\(total) min"
        }
        let hours = total / 60
        let mins = total % 60
        if hours < 24 {
            return mins == 0 ? "\(hours) h" : "\(hours) h \(mins) min"
        }
        let days = hours / 24
        let restHours = hours % 24
        return restHours == 0 ? "\(days) d" : "\(days) d \(restHours) h"
    }

    /// "1 h 12 min restantes" / "1 min restante".
    static func remaining(_ minutes: Double) -> String {
        let text = duration(minutes)
        let singular = text == "1 min" || text == "1 h" || text == "1 d"
        return singular ? "\(text) restante" : "\(text) restantes"
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first = self.first else { return self }
        return String(first).uppercased() + self.dropFirst()
    }
}
