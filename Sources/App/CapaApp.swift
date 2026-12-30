import SwiftUI
import AppKit

@main
struct CapaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let text = model.menuBarText {
            Label(text, systemImage: "square.stack.3d.up.fill")
                .labelStyle(.titleAndIcon)
        } else {
            Image(systemName: "square.stack.3d.up.fill")
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(model.statusLine)
        Divider()
        Button("Abrir Capa…") {
            MainWindow.shared.show()
        }
        Button(model.isTakingPhoto ? "Tomando foto…" : "Tomar foto ahora") {
            model.takePhotoNow()
        }
        .disabled(model.isTakingPhoto || !model.config.canConnect)
        Button("Ver última foto") {
            model.openLatestPhoto()
        }
        .disabled(model.photo == nil)
        Toggle("Tarjeta en el escritorio", isOn: $model.config.showDesktopCard)
        Divider()
        Button("Salir de Capa") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.installMainMenuIfNeeded()
        AppModel.shared.start()
        if !AppModel.shared.config.canConnect {
            MainWindow.shared.show()
        }
    }

    /// Volver a abrir la app (doble clic en Aplicaciones) muestra la ventana.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindow.shared.show()
        return true
    }

    /// Clic en el widget: llega como capa://abrir.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainWindow.shared.show()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// Una app de barra de menús no trae menú Edición; sin él no funcionan
    /// ⌘C y ⌘V en los campos de texto.
    private static func installMainMenuIfNeeded() {
        guard NSApp.mainMenu == nil else { return }
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Salir de Capa", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edición")
        editMenu.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Ventana")
        windowMenu.addItem(withTitle: "Cerrar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }
}

/// Ventana principal (ajustes y vista previa). Mientras está abierta, la app
/// aparece en el Dock como cualquier otra; al cerrarla vuelve a vivir solo en
/// la barra de menús.
final class MainWindow {
    static let shared = MainWindow()

    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainView(model: AppModel.shared))
            let created = NSWindow(contentViewController: hosting)
            created.title = "Capa"
            created.styleMask = [.titled, .closable, .miniaturizable]
            created.isReleasedWhenClosed = false
            created.center()
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                   object: created,
                                                                   queue: .main) { _ in
                NSApp.setActivationPolicy(.accessory)
            }
            window = created
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
