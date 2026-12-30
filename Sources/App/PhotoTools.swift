import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Procesado de las fotos de la cámara.
enum PhotoTools {
    /// Versión reducida de la foto para el widget. WidgetKit descarta los
    /// widgets que cargan imágenes demasiado grandes, así que nunca se le pasa la original.
    static func widgetJPEG(from original: Data, maxPixel: Int = 720, quality: Double = 0.82) -> Data? {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// ~/Pictures/Capa/<trabajo>/2026-12-30 14.05.07.jpg
    static func archive(_ jpeg: Data, jobName: String?, date: Date) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folderName = sanitize(jobName ?? "Sin nombre")
        let folder = archiveRoot.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try jpeg.write(to: folder.appendingPathComponent("\(formatter.string(from: date)).jpg"), options: .atomic)
        } catch {
            // Guardar la copia es opcional: si falla, la app sigue igual.
        }
    }

    static var archiveRoot: URL {
        return SharedStore.realHome.appendingPathComponent("Pictures/Capa", isDirectory: true)
    }

    /// Última foto a resolución completa, para abrirla desde la app.
    static var latestFullURL: URL {
        return SharedStore.supportDirectory.appendingPathComponent("ultima-foto.jpg")
    }

    private static func sanitize(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(cleaned.prefix(80))
        return limited.isEmpty || limited.hasPrefix(".") ? "Sin nombre" : limited
    }
}
