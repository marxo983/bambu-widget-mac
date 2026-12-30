import SwiftUI
import AppKit

/// Tarjeta flotante opcional: el mismo diseño del widget en una ventana sin
/// bordes pegada al escritorio. Se actualiza al instante y no depende de
/// WidgetKit, así que sirve aunque macOS no muestre el widget del sistema.
final class DesktopCard {
    static let shared = DesktopCard()

    private var panel: NSPanel?

    func update(model: AppModel) {
        guard model.config.showDesktopCard else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let size = model.config.cardSize.points

        if panel == nil {
            let created = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered,
                                  defer: false)
            created.isOpaque = false
            created.backgroundColor = NSColor.clear
            created.hasShadow = true
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            created.isMovableByWindowBackground = true
            // Justo encima de los íconos del escritorio y debajo de cualquier ventana.
            created.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            created.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            created.contentView = NSHostingView(rootView: DesktopCardView(model: model))

            if let screen = NSScreen.main {
                let visible = screen.visibleFrame
                let origin = NSPoint(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 24)
                created.setFrameOrigin(origin)
            }
            // Si el usuario ya la había movido, vuelve a donde la dejó.
            created.setFrameAutosaveName("CapaTarjetaEscritorio")
            panel = created
        }

        guard let panel = panel else { return }
        var frame = panel.frame
        if frame.size != size {
            // Cambia de tamaño sin mover la esquina superior izquierda.
            let top = frame.maxY
            frame.size = size
            frame.origin.y = top - size.height
            panel.setFrame(frame, display: true)
        }
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }
}

struct DesktopCardView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in
            WidgetFrame(size: model.config.cardSize) {
                WidgetContent(display: model.previewDisplay(at: context.date),
                              photo: model.previewPhoto,
                              size: model.config.cardSize)
            }
        }
        .contextMenu {
            Button("Abrir Capa…") {
                MainWindow.shared.show()
            }
            Button("Tomar foto ahora") {
                model.takePhotoNow()
            }
            Divider()
            ForEach(CapaSize.allCases, id: \.self) { size in
                Button(size.title) {
                    model.config.desktopCardSize = size.rawValue
                }
            }
            Divider()
            Button("Ocultar tarjeta") {
                model.config.showDesktopCard = false
            }
        }
    }
}

extension AppModel {
    /// Antes de configurar la impresora se enseña un ejemplo.
    var isShowingSample: Bool {
        return link == .needsSetup
    }

    func previewDisplay(at date: Date) -> WidgetDisplay {
        if isShowingSample {
            return WidgetDisplay(snapshot: PrinterSnapshot.sample, now: Date())
        }
        return WidgetDisplay(snapshot: snapshot, now: date)
    }

    var previewPhoto: NSImage? {
        return isShowingSample ? nil : photo
    }
}
