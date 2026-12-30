import WidgetKit
import SwiftUI
import AppKit

// Extensión de WidgetKit. No toca la red: solo lee lo que la app Capa dejó en
// la carpeta compartida y lo dibuja.

struct CapaEntry: TimelineEntry {
    let date: Date
    let snapshot: PrinterSnapshot?
    let photo: NSImage?
    let note: String?
}

struct CapaProvider: TimelineProvider {
    func placeholder(in context: Context) -> CapaEntry {
        return CapaEntry(date: Date(), snapshot: PrinterSnapshot.sample, photo: nil, note: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CapaEntry) -> Void) {
        let now = Date()
        let loaded = SharedStore.loadSnapshot()
        if context.isPreview && (loaded.snapshot == nil || loaded.snapshot?.phase == .unconfigured) {
            // Galería de widgets antes de configurar: se muestra un ejemplo.
            completion(CapaEntry(date: now, snapshot: PrinterSnapshot.sample, photo: nil, note: nil))
            return
        }
        completion(CapaEntry(date: now, snapshot: loaded.snapshot, photo: CapaProvider.loadPhoto(), note: loaded.note))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CapaEntry>) -> Void) {
        let now = Date()
        let loaded = SharedStore.loadSnapshot()
        let photo = CapaProvider.loadPhoto()

        // La primera entrada tiene que empezar ahora mismo; si no, macOS deja el widget en blanco.
        var entries: [CapaEntry] = [CapaEntry(date: now, snapshot: loaded.snapshot, photo: photo, note: loaded.note)]
        var refresh = now.addingTimeInterval(30 * 60)

        if let snapshot = loaded.snapshot, snapshot.phase.isActive {
            if snapshot.phase == .printing {
                // Una entrada por minuto: la cuenta regresiva avanza sin recargar el widget.
                var next = CapaProvider.nextMinute(after: now)
                for _ in 0..<15 {
                    entries.append(CapaEntry(date: next, snapshot: snapshot, photo: photo, note: loaded.note))
                    next = next.addingTimeInterval(60)
                }
                // Al final de ese tramo el sistema vuelve a pedir datos frescos.
                refresh = next
                // Por si no llegan: una última entrada que avisa que el dato envejeció.
                let staleAt = snapshot.updatedAt.addingTimeInterval(WidgetDisplay.staleAfter + 5)
                if staleAt > next {
                    entries.append(CapaEntry(date: staleAt, snapshot: snapshot, photo: photo, note: loaded.note))
                }
            } else {
                // En pausa o preparando: basta con una entrada que avise si los datos envejecen.
                let staleAt = snapshot.updatedAt.addingTimeInterval(WidgetDisplay.staleAfter + 5)
                if staleAt > now {
                    entries.append(CapaEntry(date: staleAt, snapshot: snapshot, photo: photo, note: loaded.note))
                }
            }
        }

        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    static func loadPhoto() -> NSImage? {
        guard let data = SharedStore.loadPhotoData() else { return nil }
        return NSImage(data: data)
    }

    static func nextMinute(after date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        let next = (seconds / 60).rounded(.down) * 60 + 60
        return Date(timeIntervalSinceReferenceDate: next)
    }
}

private func capaSize(for family: WidgetFamily) -> CapaSize {
    switch family {
    case .systemSmall: return .small
    case .systemLarge: return .large
    default: return .medium
    }
}

// MARK: - Widget "Impresión"

struct CapaStatusView: View {
    @Environment(\.widgetFamily) var family
    let entry: CapaEntry

    var body: some View {
        WidgetContent(display: WidgetDisplay(snapshot: entry.snapshot, now: entry.date, note: entry.note),
                      photo: entry.photo,
                      size: capaSize(for: family))
            .containerBackground(for: .widget) {
                WidgetBackground()
            }
            .widgetURL(URL(string: "capa://abrir"))
    }
}

struct CapaStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedStore.widgetKind, provider: CapaProvider()) { entry in
            CapaStatusView(entry: entry)
        }
        .configurationDisplayName("Impresión 3D")
        .description("Progreso, tiempo restante y la última foto de tu impresora.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Widget "Cámara"

struct CapaPhotoView: View {
    @Environment(\.widgetFamily) var family
    let entry: CapaEntry

    var body: some View {
        PhotoFirstContent(display: WidgetDisplay(snapshot: entry.snapshot, now: entry.date, note: entry.note),
                          photo: entry.photo,
                          size: capaSize(for: family))
            .containerBackground(for: .widget) {
                WidgetBackground()
            }
            .widgetURL(URL(string: "capa://abrir"))
    }
}

struct CapaPhotoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedStore.photoWidgetKind, provider: CapaProvider()) { entry in
            CapaPhotoView(entry: entry)
        }
        .configurationDisplayName("Cámara de la impresora")
        .description("La última foto de la pieza a todo el widget, con el avance encima.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct CapaWidgets: WidgetBundle {
    var body: some Widget {
        CapaStatusWidget()
        CapaPhotoWidget()
    }
}
