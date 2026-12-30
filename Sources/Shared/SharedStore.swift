import Foundation

/// Carpeta que comparten la app y el widget.
///
/// La app (sin sandbox) escribe aquí; el widget (con sandbox) solo puede leer
/// esta carpeta gracias a una excepción declarada en sus permisos.
enum SharedStore {
    static let widgetKind = "CapaStatus"
    static let photoWidgetKind = "CapaPhoto"
    static let folderName = "Capa"

    /// Carpeta de inicio real del usuario. Dentro del sandbox, las rutas
    /// habituales apuntan al contenedor del widget, así que se pregunta al sistema.
    static var realHome: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// ~/Library/Application Support/Capa
    static var supportDirectory: URL {
        return realHome.appendingPathComponent("Library/Application Support/\(folderName)", isDirectory: true)
    }

    /// ~/Library/Application Support/Capa/Shared — lo único que el widget puede leer.
    static var sharedDirectory: URL {
        return supportDirectory.appendingPathComponent("Shared", isDirectory: true)
    }

    static var snapshotURL: URL {
        return sharedDirectory.appendingPathComponent("estado.json")
    }

    static var photoURL: URL {
        return sharedDirectory.appendingPathComponent("foto.jpg")
    }

    // MARK: Lectura (app y widget)

    /// Devuelve el estado guardado y, si no se pudo leer, una pista del motivo.
    static func loadSnapshot() -> (snapshot: PrinterSnapshot?, note: String?) {
        do {
            let data = try Data(contentsOf: snapshotURL)
            return (try SnapshotCoding.decode(data), nil)
        } catch {
            let failure = error as NSError
            if failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError {
                return (nil, nil)
            }
            if failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoPermissionError {
                return (nil, "El widget no tiene permiso para leer los datos de Capa")
            }
            return (nil, "No pude leer los datos de Capa")
        }
    }

    static func loadPhotoData() -> Data? {
        return try? Data(contentsOf: photoURL)
    }

    // MARK: Escritura (solo la app)

    static func prepareDirectories() {
        try? FileManager.default.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
    }

    static func save(_ snapshot: PrinterSnapshot) {
        guard let data = try? SnapshotCoding.encode(snapshot) else { return }
        prepareDirectories()
        try? data.write(to: snapshotURL, options: .atomic)
    }

    static func savePhoto(_ jpeg: Data) {
        prepareDirectories()
        try? jpeg.write(to: photoURL, options: .atomic)
    }

    static func removePhoto() {
        try? FileManager.default.removeItem(at: photoURL)
    }
}
