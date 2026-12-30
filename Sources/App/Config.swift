import Foundation

/// Ajustes de la app. Se guardan en ~/Library/Application Support/Capa/ajustes.json,
/// con permisos de lectura solo para el usuario (ahí está el código de acceso).
struct AppConfig: Codable, Equatable {
    var host: String = ""
    var serial: String = ""
    var accessCode: String = ""
    var printerName: String = ""
    var photosEnabled: Bool = true
    var photoIntervalMinutes: Int = 5
    var archivePhotos: Bool = false
    var showMenuBarPercent: Bool = true
    var showDesktopCard: Bool = false
    var desktopCardSize: String = CapaSize.medium.rawValue
    /// Huella del certificado de la impresora por servicio ("mqtt", "camera").
    var pinnedCertificates: [String: String] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decodeIfPresent(String.self, forKey: .host) ?? ""
        serial = try values.decodeIfPresent(String.self, forKey: .serial) ?? ""
        accessCode = try values.decodeIfPresent(String.self, forKey: .accessCode) ?? ""
        printerName = try values.decodeIfPresent(String.self, forKey: .printerName) ?? ""
        photosEnabled = try values.decodeIfPresent(Bool.self, forKey: .photosEnabled) ?? true
        photoIntervalMinutes = try values.decodeIfPresent(Int.self, forKey: .photoIntervalMinutes) ?? 5
        archivePhotos = try values.decodeIfPresent(Bool.self, forKey: .archivePhotos) ?? false
        showMenuBarPercent = try values.decodeIfPresent(Bool.self, forKey: .showMenuBarPercent) ?? true
        showDesktopCard = try values.decodeIfPresent(Bool.self, forKey: .showDesktopCard) ?? false
        desktopCardSize = try values.decodeIfPresent(String.self, forKey: .desktopCardSize) ?? CapaSize.medium.rawValue
        pinnedCertificates = try values.decodeIfPresent([String: String].self, forKey: .pinnedCertificates) ?? [:]
    }

    /// Hay lo mínimo para intentar conectarse.
    var canConnect: Bool {
        return !host.isEmpty && !accessCode.isEmpty
    }

    var displayName: String {
        return printerName.isEmpty ? "Impresora 3D" : printerName
    }

    var cardSize: CapaSize {
        return CapaSize(rawValue: desktopCardSize) ?? .medium
    }

    /// Lo que obliga a reconectar si cambia.
    func sameConnection(as other: AppConfig) -> Bool {
        return host == other.host && serial == other.serial && accessCode == other.accessCode
    }
}

enum ConfigStore {
    static var fileURL: URL {
        return SharedStore.supportDirectory.appendingPathComponent("ajustes.json")
    }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return config
    }

    static func save(_ config: AppConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        let directory = SharedStore.supportDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
