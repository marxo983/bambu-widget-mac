import SwiftUI
import WidgetKit
import AppKit

// Vistas compartidas: el widget del sistema, la vista previa de la app y la
// tarjeta flotante del escritorio dibujan exactamente lo mismo.

enum CapaSize: String, CaseIterable {
    case small
    case medium
    case large

    /// Tamaño aproximado de los widgets de escritorio en macOS.
    var points: CGSize {
        switch self {
        case .small: return CGSize(width: 164, height: 164)
        case .medium: return CGSize(width: 344, height: 164)
        case .large: return CGSize(width: 344, height: 360)
        }
    }

    var title: String {
        switch self {
        case .small: return "Pequeño"
        case .medium: return "Mediano"
        case .large: return "Grande"
        }
    }
}

enum CapaMetrics {
    static let padding: CGFloat = 14
    static let cornerRadius: CGFloat = 22
}

extension Tone {
    var color: Color {
        switch self {
        case .active: return Color.green
        case .attention: return Color.orange
        case .problem: return Color.red
        case .neutral: return Color.secondary
        }
    }
}

extension Color {
    /// Color a partir de "RRGGBB".
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count >= 6, let value = UInt32(cleaned.prefix(6), radix: 16) else {
            return nil
        }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}

// MARK: - Fondo

struct WidgetBackground: View {
    @Environment(\.colorScheme) var scheme

    var body: some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private var colors: [Color] {
        if scheme == .dark {
            return [Color(red: 0.165, green: 0.165, blue: 0.18), Color(red: 0.09, green: 0.09, blue: 0.10)]
        }
        return [Color.white, Color(red: 0.95, green: 0.95, blue: 0.97)]
    }
}

// MARK: - Contenido principal

struct WidgetContent: View {
    let display: WidgetDisplay
    let photo: NSImage?
    let size: CapaSize

    var body: some View {
        Group {
            switch size {
            case .small:
                InfoColumn(display: display, headlineSize: 46, showsJob: false)
            case .medium:
                MediumLayout(display: display, photo: photo)
            case .large:
                LargeLayout(display: display, photo: photo)
            }
        }
        .padding(CapaMetrics.padding)
    }
}

struct MediumLayout: View {
    let display: WidgetDisplay
    let photo: NSImage?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            InfoColumn(display: display, headlineSize: 44, showsJob: false)
                .frame(width: 138)
            if display.showsPhoto || display.stats.isEmpty {
                PhotoPane(display: display, photo: photo)
            } else {
                StatsColumn(stats: display.stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
}

struct LargeLayout: View {
    let display: WidgetDisplay
    let photo: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PhotoPane(display: display, photo: photo)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .top, spacing: 16) {
                InfoColumn(display: display, headlineSize: 44, showsJob: true)
                if !display.stats.isEmpty {
                    StatsColumn(stats: display.stats)
                        .frame(width: 128)
                        .padding(.top, 2)
                }
            }
            .frame(height: 132)
        }
    }
}

// MARK: - Columna de texto

struct InfoColumn: View {
    let display: WidgetDisplay
    let headlineSize: CGFloat
    let showsJob: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StatusLabel(text: display.statusLabel, tone: display.tone)
            if showsJob, let job = display.jobName, job != display.primary {
                Text(job)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 1)
            }
            Spacer(minLength: 2)
            HeadlineView(headline: display.headline, size: headlineSize)
            if let fraction = display.fraction {
                ProgressBar(fraction: fraction, tone: display.tone)
                    .padding(.top, 3)
            }
            Spacer(minLength: 4)
            if let primary = display.primary {
                Text(primary)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let secondary = display.secondary {
                Text(secondary)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct StatusLabel: View {
    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .kerning(0.3)
            .foregroundStyle(tone.color)
            .lineLimit(1)
            .widgetAccentable()
    }
}

struct HeadlineView: View {
    let headline: Headline
    let size: CGFloat

    var body: some View {
        switch headline {
        case .percent(let value):
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(value)")
                    .font(.system(size: size, weight: .light))
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: size * 0.5, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        case .word(let word):
            Text(word)
                .font(.system(size: size * 0.8, weight: .light))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        case .phrase(let phrase):
            Text(phrase)
                .font(.system(size: size * 0.42, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.72, weight: .light))
                .foregroundStyle(.secondary)
        }
    }
}

struct ProgressBar: View {
    let fraction: Double
    let tone: Tone

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(tone.color)
                    .frame(width: fillWidth(in: proxy.size))
                    .widgetAccentable()
            }
        }
        .frame(height: 5)
    }

    private func fillWidth(in size: CGSize) -> CGFloat {
        let clamped = CGFloat(min(max(fraction, 0), 1))
        return max(size.height, size.width * clamped)
    }
}

// MARK: - Datos secundarios

struct StatsColumn: View {
    let stats: [StatItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(stats) { item in
                HStack(spacing: 5) {
                    Text(item.label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let hex = item.swatch, let color = Color(hex: hex) {
                        FilamentDot(color: color)
                    }
                    Text(item.value)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
    }
}

struct FilamentDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5)
            }
            .frame(width: 9, height: 9)
    }
}

// MARK: - Foto

/// Imagen de la cámara lista para escalar; en los estilos teñidos de macOS se
/// muestra desaturada en lugar de convertirse en una mancha de color.
@ViewBuilder
func capaPhoto(_ image: NSImage) -> some View {
    #if SDK15
    if #available(macOS 15.0, *) {
        Image(nsImage: image)
            .resizable()
            .widgetAccentedRenderingMode(.desaturated)
    } else {
        Image(nsImage: image)
            .resizable()
    }
    #else
    Image(nsImage: image)
        .resizable()
    #endif
}

struct PhotoPane: View {
    @Environment(\.widgetRenderingMode) var renderingMode
    let display: WidgetDisplay
    let photo: NSImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let photo = photo {
                Color.clear
                    .overlay {
                        capaPhoto(photo).scaledToFill()
                    }
                    .clipped()
                if renderingMode == .fullColor, let caption = display.photoCaption {
                    PhotoChip(text: caption)
                        .padding(7)
                }
            } else {
                PhotoPlaceholder(fraction: display.fraction ?? 0, tone: display.tone)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(ContainerRelativeShape())
    }
}

struct PhotoChip: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "camera.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.5), in: Capsule())
    }
}

/// Lo que se ve mientras no hay foto: una pieza hecha de capas que se va llenando.
struct PhotoPlaceholder: View {
    let fraction: Double
    let tone: Tone

    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            LayerStack(fraction: fraction, tone: tone)
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
        }
    }
}

struct LayerStack: View {
    let fraction: Double
    let tone: Tone

    /// Ancho relativo de cada capa, de arriba hacia abajo.
    static let profile: [CGFloat] = [0.36, 0.48, 0.62, 0.78, 0.92, 1.0, 0.95, 0.80, 0.55]

    var body: some View {
        GeometryReader { proxy in
            let profile = LayerStack.profile
            let count = profile.count
            let filled = Int((min(max(fraction, 0), 1) * Double(count)).rounded(.down))
            let slot = proxy.size.height / CGFloat(count)
            let barHeight = min(max(slot * 0.58, 2), 10)
            let maxWidth = min(proxy.size.width, proxy.size.height * 1.25)
            VStack(spacing: max(slot - barHeight, 1)) {
                ForEach(0..<count, id: \.self) { index in
                    LayerBar(isFilled: index >= count - filled, tone: tone)
                        .frame(width: maxWidth * profile[index], height: barHeight)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
        }
    }
}

struct LayerBar: View {
    let isFilled: Bool
    let tone: Tone

    var body: some View {
        if isFilled {
            Capsule()
                .fill(tone.color)
                .widgetAccentable()
        } else {
            Capsule()
                .fill(Color.primary.opacity(0.14))
        }
    }
}

// MARK: - Variante "solo foto"

/// Foto a todo el widget con el avance encima. Si todavía no hay foto, o el
/// escritorio usa un estilo teñido, se muestra el diseño normal.
struct PhotoFirstContent: View {
    @Environment(\.widgetRenderingMode) var renderingMode
    let display: WidgetDisplay
    let photo: NSImage?
    let size: CapaSize

    var body: some View {
        if let photo = photo, renderingMode == .fullColor {
            ZStack(alignment: .bottomLeading) {
                Color.black
                    .overlay {
                        capaPhoto(photo).scaledToFill()
                    }
                    .clipped()
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.72)],
                               startPoint: .center,
                               endPoint: .bottom)
                PhotoOverlayText(display: display, large: size != .small)
                    .padding(CapaMetrics.padding)
            }
            .environment(\.colorScheme, .dark)
        } else {
            WidgetContent(display: display, photo: photo, size: size)
        }
    }
}

struct PhotoOverlayText: View {
    let display: WidgetDisplay
    let large: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            StatusLabel(text: display.statusLabel, tone: display.tone)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HeadlineView(headline: display.headline, size: large ? 40 : 34)
                    .foregroundStyle(Color.white)
                if large, let primary = display.primary {
                    Text(primary)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(1)
                }
            }
            if !large, let primary = display.primary {
                Text(primary)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if let fraction = display.fraction {
                ProgressBar(fraction: fraction, tone: display.tone)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Marco para usar las vistas fuera de WidgetKit

/// Dibuja el contenido con el mismo aspecto que un widget del sistema.
struct WidgetFrame<Content: View>: View {
    let size: CapaSize
    let content: Content

    init(size: CapaSize, @ViewBuilder content: () -> Content) {
        self.size = size
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapaMetrics.cornerRadius, style: .continuous)
        content
            .frame(width: size.points.width, height: size.points.height)
            .background {
                WidgetBackground()
            }
            .containerShape(shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
    }
}
