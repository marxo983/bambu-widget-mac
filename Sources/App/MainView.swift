import SwiftUI
import AppKit

/// Ventana principal: vista previa del widget arriba y ajustes abajo.
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PreviewHeader(model: model)
            Form {
                printerSection
                photoSection
                generalSection
            }
            .formStyle(.grouped)
        }
        .frame(width: 500, height: 780)
    }

    // MARK: Impresora

    private var printerSection: some View {
        Section {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if model.link == .connecting {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            ForEach(model.discovered) { printer in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(printer.displayName)
                        Text("\(printer.host) · \(printer.serial)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Usar") {
                        model.useDiscovered(printer)
                    }
                }
            }

            TextField("Dirección IP", text: $model.draftHost, prompt: Text("192.168.1.50"))
                .autocorrectionDisabled()
            TextField("Código de acceso", text: $model.draftAccessCode, prompt: Text("8 caracteres"))
                .autocorrectionDisabled()
                .font(.body.monospaced())
            TextField("Número de serie", text: $model.draftSerial, prompt: Text("Opcional, se detecta solo"))
                .autocorrectionDisabled()

            HStack {
                Button(model.isSearching ? "Buscando…" : "Buscar en la red") {
                    model.searchPrinters()
                }
                .disabled(model.isSearching)
                Spacer()
                Button("Conectar") {
                    model.connectFromDraft()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canConnectFromDraft)
            }

            if let note = model.searchNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Impresora")
        } footer: {
            Text("En la pantalla de la impresora: la dirección IP está en Ajustes › Red y el código de acceso en Ajustes › Solo LAN (basta con leerlo, no hay que activar ese modo). Capa solo lee el estado y la cámara por tu red local; nunca le envía órdenes a la impresora.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusColor: Color {
        switch model.link {
        case .connected: return Color.green
        case .connecting: return Color.yellow
        case .problem: return Color.red
        case .needsSetup: return Color.gray
        }
    }

    private var statusText: String {
        switch model.link {
        case .connected:
            let name = model.config.printerName
            return name.isEmpty ? "Conectada" : "Conectada · \(name)"
        case .connecting:
            return "Conectando…"
        case .problem(let text):
            return text
        case .needsSetup:
            return "Escribe la dirección IP y el código de acceso para conectar"
        }
    }

    // MARK: Fotos

    private var photoSection: some View {
        Section {
            Toggle("Tomar fotos durante la impresión", isOn: $model.config.photosEnabled)
            Picker("Frecuencia", selection: $model.config.photoIntervalMinutes) {
                ForEach([1, 2, 5, 10, 15, 30], id: \.self) { minutes in
                    Text(minutes == 1 ? "Cada minuto" : "Cada \(minutes) minutos")
                        .tag(minutes)
                }
            }
            .disabled(!model.config.photosEnabled)
            Toggle("Guardar una copia de cada foto", isOn: $model.config.archivePhotos)
                .disabled(!model.config.photosEnabled)

            HStack {
                Button(model.isTakingPhoto ? "Tomando foto…" : "Tomar foto ahora") {
                    model.takePhotoNow()
                }
                .disabled(model.isTakingPhoto || !model.config.canConnect)
                Button("Ver última foto") {
                    model.openLatestPhoto()
                }
                .disabled(model.photo == nil)
                Spacer()
                if model.config.archivePhotos {
                    Button("Abrir carpeta") {
                        model.openArchiveFolder()
                    }
                }
            }

            if let note = model.photoNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Fotos")
        } footer: {
            Text("Las copias se guardan en Imágenes › Capa, en una carpeta por impresión: sirven para armar un timelapse.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section {
            Toggle("Abrir Capa al iniciar sesión", isOn: launchBinding)
            if let note = model.launchNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Porcentaje en la barra de menús", isOn: $model.config.showMenuBarPercent)
            Toggle("Tarjeta flotante en el escritorio", isOn: $model.config.showDesktopCard)
            if model.config.showDesktopCard {
                Picker("Tamaño de la tarjeta", selection: $model.config.desktopCardSize) {
                    ForEach(CapaSize.allCases, id: \.self) { size in
                        Text(size.title)
                            .tag(size.rawValue)
                    }
                }
            }
        } header: {
            Text("General")
        } footer: {
            Text("Para poner el widget: clic derecho en el escritorio › Editar widgets › Capa, y arrastra el tamaño que quieras. Capa tiene que estar abierta (vive en la barra de menús) para que el widget se actualice.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var launchBinding: Binding<Bool> {
        return Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
    }
}

/// Vista previa en vivo, sobre un fondo que recuerda a un escritorio.
struct PreviewHeader: View {
    @ObservedObject var model: AppModel

    static let stageHeight: CGFloat = 190

    var body: some View {
        VStack(spacing: 12) {
            TimelineView(.periodic(from: Date(), by: 30)) { context in
                preview(at: context.date)
            }
            .frame(height: PreviewHeader.stageHeight)

            Picker("Tamaño", selection: $model.previewSize) {
                ForEach(CapaSize.allCases, id: \.self) { option in
                    Text(option.title)
                        .tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 270)

            if model.isShowingSample {
                Text("Ejemplo: así se verá cuando conectes tu impresora")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Color(red: 0.36, green: 0.50, blue: 0.62), Color(red: 0.20, green: 0.28, blue: 0.37)],
                           startPoint: .top,
                           endPoint: .bottom)
        }
    }

    private func preview(at date: Date) -> some View {
        let size = model.previewSize
        let points = size.points
        let scale = min(1, PreviewHeader.stageHeight / points.height)
        return WidgetFrame(size: size) {
            WidgetContent(display: model.previewDisplay(at: date), photo: model.previewPhoto, size: size)
        }
        .shadow(color: Color.black.opacity(0.3), radius: 16, x: 0, y: 8)
        .scaleEffect(scale)
        .frame(width: points.width * scale, height: points.height * scale)
    }
}
