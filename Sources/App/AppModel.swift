import SwiftUI
import AppKit
import WidgetKit
import ServiceManagement

enum LinkState: Equatable {
    case needsSetup
    case connecting
    case connected
    case problem(String)
}

/// Estado de la app y motor que habla con la impresora.
///
/// Las propiedades publicadas se tocan solo en el hilo principal. Todo lo
/// demás (conexión, fotos, escritura de archivos) vive en `queue`.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // MARK: Publicado (hilo principal)

    @Published var config: AppConfig {
        didSet { configChanged(from: oldValue) }
    }
    @Published private(set) var snapshot = PrinterSnapshot()
    @Published private(set) var photo: NSImage?
    @Published private(set) var link: LinkState = .needsSetup
    @Published private(set) var discovered: [DiscoveredPrinter] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchNote: String?
    @Published private(set) var photoNote: String?
    @Published private(set) var isTakingPhoto = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchNote: String?

    /// Lo que se está escribiendo en la ventana antes de pulsar Conectar.
    @Published var draftHost = ""
    @Published var draftSerial = ""
    @Published var draftAccessCode = ""
    /// Tamaño que enseña la vista previa de la ventana.
    @Published var previewSize: CapaSize = .medium

    private var suppressEngineSync = false
    private var started = false

    // MARK: Motor (solo en `queue`)

    private let queue = DispatchQueue(label: "capa.motor")
    private var settings = AppConfig()
    private var client: MQTTClient?
    private var raw = RawPrinterState()
    private var generation = 0
    private var failures = 0
    private var isOnline = false
    private var linkCache: LinkState = .needsSetup
    private var hasEverHadData = false
    private var current = PrinterSnapshot()
    private var previousPhase: PrintPhase = .unconfigured
    private var lastDataAt = Date.distantPast
    private var finishedAt: Date?
    private var restoredFinish: (job: String?, date: Date)?
    private var photoTakenAt: Date?
    private var lastPhotoAttempt: Date?
    private var capturing = false
    private var reconnectItem: DispatchWorkItem?
    private var watchdogItem: DispatchWorkItem?
    private var photoItem: DispatchWorkItem?
    private var reloadItem: DispatchWorkItem?
    private var ticker: DispatchSourceTimer?
    private var lastShown: PrinterSnapshot?
    private var lastShownAt = Date.distantPast
    private var lastSaved: PrinterSnapshot?
    private var lastSavedAt = Date.distantPast
    private var lastReloaded: PrinterSnapshot?
    private var lastReloadAt = Date.distantPast
    private var lastDiscoveryAt = Date.distantPast
    private var discovery: PrinterDiscovery?

    private init() {
        let loaded = ConfigStore.load()
        config = loaded
        settings = loaded
        draftHost = loaded.host
        draftSerial = loaded.serial
        draftAccessCode = loaded.accessCode
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if let data = SharedStore.loadPhotoData() {
            photo = NSImage(data: data)
        }
    }

    // MARK: - Acciones desde la interfaz (hilo principal)

    func start() {
        guard !started else { return }
        started = true
        SharedStore.prepareDirectories()
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                              object: nil,
                                                              queue: .main) { [weak self] _ in
            self?.reconnect()
        }
        let initial = config
        queue.async {
            self.settings = initial
            self.discovery = PrinterDiscovery(queue: self.queue)
            self.restoreSavedState()
            self.startTicker()
            self.restart()
        }
        DesktopCard.shared.update(model: self)
    }

    /// Guarda los datos de la impresora y se conecta desde cero.
    func connect(host: String, serial: String, accessCode: String, name: String) {
        var updated = config
        updated.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.serial = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        updated.accessCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.printerName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Volver a conectar a mano es la forma de aceptar un certificado nuevo.
        updated.pinnedCertificates = [:]
        let applied = updated
        suppressEngineSync = true
        config = applied
        suppressEngineSync = false
        queue.async {
            self.settings = applied
            self.restart()
        }
    }

    /// Hay dirección y código escritos: se puede pulsar Conectar.
    var canConnectFromDraft: Bool {
        let host = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = draftAccessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        return !host.isEmpty && !code.isEmpty
    }

    func useDiscovered(_ printer: DiscoveredPrinter) {
        draftHost = printer.host
        draftSerial = printer.serial
    }

    func connectFromDraft() {
        let host = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = config.printerName
        if let match = discovered.first(where: { $0.host == host }) {
            name = match.displayName
        }
        connect(host: draftHost, serial: draftSerial, accessCode: draftAccessCode, name: name)
    }

    func reconnect() {
        queue.async {
            guard self.settings.canConnect else { return }
            self.restart()
        }
    }

    func takePhotoNow() {
        queue.async {
            self.capturePhoto()
        }
    }

    func searchPrinters() {
        guard !isSearching else { return }
        isSearching = true
        searchNote = nil
        discovered = []
        queue.async {
            self.runDiscovery(duration: 12, manual: true)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchNote = nil
        } catch {
            launchNote = "macOS no permitió cambiarlo: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openLatestPhoto() {
        let url = PhotoTools.latestFullURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        }
    }

    func openArchiveFolder() {
        let url = PhotoTools.archiveRoot
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    /// Texto junto al ícono de la barra de menús.
    var menuBarText: String? {
        guard config.showMenuBarPercent else { return nil }
        if snapshot.phase == .printing || snapshot.phase == .paused {
            return "\(snapshot.percent)%"
        }
        return nil
    }

    /// Resumen de una línea para el menú.
    var statusLine: String {
        switch link {
        case .needsSetup:
            return "Falta conectar la impresora"
        case .connecting:
            return "Conectando…"
        case .problem(let text):
            return text
        case .connected:
            let display = WidgetDisplay(snapshot: snapshot, now: Date())
            var parts: [String] = [display.statusLabel.lowercased().capitalizedFirst]
            if case .percent(let value) = display.headline {
                parts.append("\(value)%")
            }
            if let primary = display.primary, snapshot.phase == .printing {
                parts.append(primary)
            }
            return parts.joined(separator: " · ")
        }
    }

    private func configChanged(from old: AppConfig) {
        guard config != old else { return }
        ConfigStore.save(config)
        if config.showDesktopCard != old.showDesktopCard || config.desktopCardSize != old.desktopCardSize {
            DesktopCard.shared.update(model: self)
        }
        if suppressEngineSync { return }
        // Desde la interfaz solo cambian las opciones; los datos de conexión pasan por connect().
        let copy = config
        queue.async {
            self.settings.photosEnabled = copy.photosEnabled
            self.settings.photoIntervalMinutes = copy.photoIntervalMinutes
            self.settings.archivePhotos = copy.archivePhotos
            self.settings.showMenuBarPercent = copy.showMenuBarPercent
            self.settings.showDesktopCard = copy.showDesktopCard
            self.settings.desktopCardSize = copy.desktopCardSize
            self.settings.printerName = copy.printerName
            self.optionsChanged()
        }
    }

    // MARK: - Motor: conexión

    private func restoreSavedState() {
        guard let saved = SharedStore.loadSnapshot().snapshot else { return }
        photoTakenAt = saved.photoTakenAt
        if (saved.phase == .finished || saved.phase == .failed), let date = saved.finishedAt {
            restoredFinish = (saved.jobName, date)
        }
    }

    private func startTicker() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        ticker = timer
    }

    private func restart() {
        generation += 1
        client?.stop()
        client = nil
        reconnectItem?.cancel()
        watchdogItem?.cancel()
        raw = RawPrinterState()
        isOnline = false
        failures = 0

        guard settings.canConnect else {
            var empty = PrinterSnapshot()
            empty.phase = .unconfigured
            empty.printerName = settings.displayName
            empty.photosEnabled = settings.photosEnabled
            current = empty
            previousPhase = .unconfigured
            setLink(.needsSetup)
            publish(empty, urgent: true)
            return
        }
        setLink(.connecting)
        openConnection()
    }

    private func openConnection() {
        let token = generation
        let trust = PrinterTrust(expectedSerial: settings.serial, pinnedFingerprint: settings.pinnedCertificates["mqtt"])
        let client = MQTTClient(host: settings.host,
                                port: 8883,
                                username: "bblp",
                                password: settings.accessCode,
                                tlsOptions: trust.makeTLSOptions(queue: queue),
                                queue: queue)
        client.onEvent = { [weak self] event in
            guard let self = self, self.generation == token else { return }
            self.handle(event, trust: trust)
        }
        self.client = client
        client.start()
    }

    private func handle(_ event: MQTTClient.Event, trust: PrinterTrust) {
        switch event {
        case .connected:
            adoptIdentity(from: trust, service: "mqtt")
            if settings.serial.isEmpty {
                // Sin número de serie: se escucha todo y se toma del primer mensaje.
                client?.subscribe("device/+/report")
            } else {
                client?.subscribe("device/\(settings.serial)/report")
                requestFullStatus()
            }
            armWatchdog()

        case .message(let topic, let payload):
            handleMessage(topic: topic, payload: payload)

        case .refused(let code):
            client = nil
            let text: String
            if code == 4 || code == 5 {
                text = "La impresora no aceptó el código de acceso"
            } else {
                text = "La impresora rechazó la conexión (código \(code))"
            }
            connectionLost(reason: text, retryAfter: 30, immediate: true)

        case .closed(let reason):
            client = nil
            connectionLost(reason: trust.rejection ?? reason, retryAfter: nil, immediate: false)
        }
    }

    /// Recuerda el certificado la primera vez y, si faltaba, toma el número de serie de su nombre.
    private func adoptIdentity(from trust: PrinterTrust, service: String) {
        var changed = false
        if trust.basis == .firstUse, let fingerprint = trust.fingerprint,
           settings.pinnedCertificates[service] != fingerprint {
            settings.pinnedCertificates[service] = fingerprint
            changed = true
        }
        if settings.serial.isEmpty, let name = trust.commonName, PrinterTrust.looksLikeSerial(name) {
            settings.serial = name.uppercased()
            changed = true
        }
        if changed {
            pushConnectionFieldsToUI()
        }
    }

    private func requestFullStatus() {
        guard !settings.serial.isEmpty else { return }
        let payload = Data("{\"pushing\": {\"sequence_id\": \"0\", \"command\": \"pushall\"}}".utf8)
        client?.publish(topic: "device/\(settings.serial)/request", payload: payload)
    }

    private func handleMessage(topic: String, payload: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: payload),
              let json = object as? [String: Any] else {
            return
        }
        if settings.serial.isEmpty {
            let parts = topic.split(separator: "/")
            if parts.count == 3, parts[0] == "device", PrinterTrust.looksLikeSerial(String(parts[1])) {
                settings.serial = String(parts[1]).uppercased()
                pushConnectionFieldsToUI()
                requestFullStatus()
            }
        }
        guard let print = json["print"] as? [String: Any] else { return }
        if let command = print["command"] as? String, command != "push_status" {
            return
        }
        raw.apply(print)

        watchdogItem?.cancel()
        failures = 0
        lastDataAt = Date()
        hasEverHadData = true
        isOnline = true
        setLink(.connected)
        refresh()
    }

    /// Si la impresora acepta la conexión pero no manda nada, casi siempre el número de serie está mal.
    private func armWatchdog() {
        watchdogItem?.cancel()
        let token = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == token, !self.isOnline else { return }
            self.setLink(.problem("Conectada, pero la impresora no envía datos. Revisa el número de serie."))
        }
        watchdogItem = item
        queue.asyncAfter(deadline: .now() + 15, execute: item)
    }

    private func connectionLost(reason: String, retryAfter: TimeInterval?, immediate: Bool) {
        watchdogItem?.cancel()
        failures += 1
        let wasOnline = isOnline

        if immediate || !wasOnline || failures >= 2 {
            // Un solo corte breve no se anuncia; al segundo fallo seguido sí.
            isOnline = false
            setLink(.problem(reason))
            markOffline(reason: reason)
        } else {
            setLink(.connecting)
        }

        let steps: [TimeInterval] = [2, 5, 10, 20, 30, 60]
        let delay = retryAfter ?? steps[min(failures - 1, steps.count - 1)]
        scheduleReconnect(after: delay)

        // Quizá el router le dio otra dirección IP: se busca por número de serie.
        let now = Date()
        if !immediate && !settings.serial.isEmpty && failures >= 3 && now.timeIntervalSince(lastDiscoveryAt) > 30 * 60 {
            runDiscovery(duration: 6, manual: false)
        }
    }

    private func scheduleReconnect(after delay: TimeInterval) {
        reconnectItem?.cancel()
        let token = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == token, self.client == nil else { return }
            self.openConnection()
        }
        reconnectItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func markOffline(reason: String) {
        var s = current
        s.printerName = settings.displayName
        s.photosEnabled = settings.photosEnabled
        s.phase = .offline
        s.stage = nil
        s.detail = reason
        if !hasEverHadData {
            s.updatedAt = Date(timeIntervalSince1970: 0)
        }
        current = s
        publish(s, urgent: true)
    }

    // MARK: - Motor: estado

    private func refresh() {
        let now = Date()
        var s = raw.makeSnapshot(name: settings.displayName, photosEnabled: settings.photosEnabled, now: now)
        let phase = s.phase
        var urgent = false

        if phase != previousPhase {
            let wasActive = previousPhase.isActive
            let ended = phase == .finished || phase == .failed
            if ended && wasActive {
                // Terminó mientras mirábamos: se anota la hora y se toma la foto final.
                finishedAt = now
                restoredFinish = nil
                schedulePhoto(after: 4)
            } else if ended {
                // Ya estaba terminada al conectar: se usa la hora guardada si es el mismo trabajo.
                if let restored = restoredFinish, restored.job == s.jobName {
                    finishedAt = restored.date
                } else {
                    finishedAt = nil
                }
            } else {
                finishedAt = nil
                if phase.isActive && !wasActive && previousPhase != .unconfigured {
                    // Empezó un trabajo nuevo: primera foto en cuanto arranca.
                    schedulePhoto(after: 30)
                }
            }
            previousPhase = phase
            urgent = true
        }

        if phase == .finished || phase == .failed {
            s.finishedAt = finishedAt
        }
        s.photoTakenAt = photoTakenAt
        current = s
        publish(s, urgent: urgent)
    }

    private func optionsChanged() {
        if isOnline {
            refresh()
        } else {
            var s = current
            s.printerName = settings.displayName
            s.photosEnabled = settings.photosEnabled
            current = s
            publish(s, urgent: true)
        }
    }

    private func tick() {
        guard settings.canConnect, isOnline else { return }
        let now = Date()
        // Latido: mantiene fresca la hora del dato mientras la conexión siga viva.
        refresh()

        guard settings.photosEnabled, !capturing, current.phase.isActive else { return }
        if let attempt = lastPhotoAttempt, now.timeIntervalSince(attempt) < 60 {
            return
        }
        let interval = TimeInterval(max(1, settings.photoIntervalMinutes) * 60)
        if let taken = photoTakenAt, now.timeIntervalSince(taken) < interval {
            return
        }
        capturePhoto()
    }

    // MARK: - Motor: archivo y widgets

    private func publish(_ s: PrinterSnapshot, urgent: Bool) {
        let now = Date()
        // La interfaz solo se redibuja si cambió algo visible (o cada 15 s, por la cuenta regresiva).
        let visibleChange = lastShown.map { !$0.sameContent(as: s) } ?? true
        if urgent || visibleChange || now.timeIntervalSince(lastShownAt) >= 15 {
            lastShown = s
            lastShownAt = now
            DispatchQueue.main.async {
                self.snapshot = s
            }
        }
        let significant = urgent || AppModel.differs(lastSaved, s, includingPercent: true)
        let changed = lastSaved.map { !$0.sameContent(as: s) } ?? true
        let age = now.timeIntervalSince(lastSavedAt)
        if significant || (changed && age >= 5) || age >= 60 {
            SharedStore.save(s)
            lastSaved = s
            lastSavedAt = now
        }
        considerReload(s, urgent: urgent, now: now)
    }

    /// ¿Cambió algo que se nota a simple vista?
    private static func differs(_ old: PrinterSnapshot?, _ new: PrinterSnapshot, includingPercent: Bool) -> Bool {
        guard let old = old else { return true }
        if old.phase != new.phase { return true }
        if old.stage != new.stage { return true }
        if old.jobName != new.jobName { return true }
        if old.detail != new.detail { return true }
        if old.photoTakenAt != new.photoTakenAt { return true }
        if old.finishedAt != new.finishedAt { return true }
        if old.photosEnabled != new.photosEnabled { return true }
        if includingPercent && old.percent != new.percent { return true }
        return false
    }

    /// macOS limita cuántas veces al día se puede recargar un widget, así que
    /// solo se pide cuando cambia algo importante o cuando lo que muestra el
    /// widget (que avanza solo, minuto a minuto) se alejó de la realidad.
    private func considerReload(_ s: PrinterSnapshot, urgent: Bool, now: Date) {
        guard let shown = lastReloaded else {
            scheduleReload(after: 0.5)
            return
        }
        let important = urgent || AppModel.differs(shown, s, includingPercent: false)
        if important {
            scheduleReload(after: 1)
            return
        }

        let since = now.timeIntervalSince(lastReloadAt)
        var drifted = false
        if s.phase == .printing {
            let projected = WidgetDisplay.project(shown, now: now)
            if abs(projected.percent - s.percent) >= 3 {
                drifted = true
            }
            if let expected = projected.remaining, let actual = s.remainingMinutes, abs(expected - Double(actual)) >= 5 {
                drifted = true
            }
        } else if shown.percent != s.percent {
            drifted = true
        }

        if drifted && since >= 60 {
            scheduleReload(after: 1)
        } else if !shown.sameContent(as: s) && since >= 300 {
            scheduleReload(after: 1)
        } else if s.phase.isActive && since >= 600 {
            scheduleReload(after: 1)
        }
    }

    private func scheduleReload(after delay: TimeInterval) {
        if reloadItem != nil {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.reloadItem = nil
            let s = self.current
            SharedStore.save(s)
            self.lastSaved = s
            self.lastSavedAt = Date()
            self.lastReloaded = s
            self.lastReloadAt = Date()
            DispatchQueue.main.async {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        reloadItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - Motor: fotos

    private func schedulePhoto(after delay: TimeInterval) {
        guard settings.photosEnabled else { return }
        photoItem?.cancel()
        let token = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == token else { return }
            self.capturePhoto()
        }
        photoItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func capturePhoto() {
        guard !capturing else { return }
        guard settings.canConnect else {
            setPhotoStatus(taking: false, note: "Primero conecta la impresora")
            return
        }
        capturing = true
        lastPhotoAttempt = Date()
        setPhotoStatus(taking: true, note: nil)

        let token = generation
        let trust = PrinterTrust(expectedSerial: settings.serial, pinnedFingerprint: settings.pinnedCertificates["camera"])
        CameraClient.capture(host: settings.host,
                             accessCode: settings.accessCode,
                             tlsOptions: trust.makeTLSOptions(queue: queue),
                             queue: queue) { [weak self] result in
            guard let self = self else { return }
            self.capturing = false
            guard self.generation == token else {
                self.setPhotoStatus(taking: false, note: nil)
                return
            }
            switch result {
            case .success(let jpeg):
                self.storePhoto(jpeg, trust: trust)
            case .failure(let error):
                self.setPhotoStatus(taking: false, note: trust.rejection ?? AppModel.describe(error))
            }
        }
    }

    private func storePhoto(_ jpeg: Data, trust: PrinterTrust) {
        guard let small = PhotoTools.widgetJPEG(from: jpeg) else {
            setPhotoStatus(taking: false, note: "La cámara envió una imagen que no pude leer")
            return
        }
        let now = Date()
        adoptIdentity(from: trust, service: "camera")
        SharedStore.savePhoto(small)
        try? jpeg.write(to: PhotoTools.latestFullURL, options: .atomic)
        if settings.archivePhotos {
            PhotoTools.archive(jpeg, jobName: current.jobName, date: now)
        }
        photoTakenAt = now

        let image = NSImage(data: small)
        DispatchQueue.main.async {
            self.photo = image
            self.isTakingPhoto = false
            self.photoNote = nil
        }
        var s = current
        s.photoTakenAt = now
        current = s
        publish(s, urgent: true)
    }

    private static func describe(_ error: CameraClient.CameraError) -> String {
        switch error {
        case .unreachable(let text):
            return "Cámara: " + text.prefix(1).lowercased() + String(text.dropFirst())
        case .rejected:
            return "La cámara no aceptó la conexión. Revisa el código de acceso."
        case .timeout:
            return "La cámara no respondió a tiempo"
        case .invalidImage:
            return "La cámara envió una imagen incompleta"
        }
    }

    // MARK: - Motor: búsqueda en la red

    private func runDiscovery(duration: TimeInterval, manual: Bool) {
        guard let discovery = discovery else { return }
        lastDiscoveryAt = Date()
        discovery.start(duration: duration, onFound: { [weak self] printer in
            guard let self = self else { return }
            if manual {
                DispatchQueue.main.async {
                    if let index = self.discovered.firstIndex(where: { $0.serial == printer.serial }) {
                        self.discovered[index] = printer
                    } else {
                        self.discovered.append(printer)
                    }
                }
            }
            // La impresora conocida cambió de dirección: se sigue sola.
            if !self.settings.serial.isEmpty,
               printer.serial.caseInsensitiveCompare(self.settings.serial) == .orderedSame,
               printer.host != self.settings.host,
               !self.isOnline {
                self.settings.host = printer.host
                self.pushConnectionFieldsToUI()
                self.restart()
            }
        }, onFinish: { [weak self] opened in
            guard let self = self, manual else { return }
            DispatchQueue.main.async {
                self.isSearching = false
                if !opened {
                    self.searchNote = "No pude escuchar la red. Escribe la dirección IP a mano."
                } else if self.discovered.isEmpty {
                    self.searchNote = "No encontré impresoras. Revisa que esté encendida y en la misma red Wi-Fi, o escribe la dirección IP a mano."
                }
            }
        })
    }

    // MARK: - Motor → interfaz

    private func setLink(_ state: LinkState) {
        if linkCache == state {
            return
        }
        linkCache = state
        DispatchQueue.main.async {
            self.link = state
        }
    }

    private func setPhotoStatus(taking: Bool, note: String?) {
        DispatchQueue.main.async {
            self.isTakingPhoto = taking
            self.photoNote = note
        }
    }

    /// Copia a los ajustes visibles lo que el motor aprendió (serie, dirección, certificado).
    private func pushConnectionFieldsToUI() {
        let copy = settings
        DispatchQueue.main.async {
            var updated = self.config
            updated.host = copy.host
            updated.serial = copy.serial
            updated.pinnedCertificates = copy.pinnedCertificates
            self.suppressEngineSync = true
            self.config = updated
            self.suppressEngineSync = false
            // Los campos de la ventana siguen lo que el motor aprendió.
            if !copy.host.isEmpty {
                self.draftHost = copy.host
            }
            if !copy.serial.isEmpty {
                self.draftSerial = copy.serial
            }
        }
    }
}
