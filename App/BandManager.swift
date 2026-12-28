// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
//
// Conexão Bluetooth com a pulseira, no protocolo SAP da Samsung. Tudo roda na fila principal.
// Adaptado de Lun0105/bringing_fit3_into_IOS, que segue GokulArumugam/Fit3Bridge e
// yuriyurin/Fit3-App (todos GPL-3.0). A ordem das etapas e os tempos de espera são os que foram
// testados lá com uma pulseira real: não mude sem testar numa também.
import Combine
import CoreBluetooth
import Fit3Kit
import Foundation
import UIKit

enum BandUUID {
    static let service = CBUUID(string: "00001A1A-0000-1000-8000-00805F9B34FB")
    static let notify = CBUUID(string: "797AE4E9-2E58-4FE8-B48D-B5C79599FB9B")
    static let write = CBUUID(string: "63E30BAD-4206-4596-839F-E47CBF7A4B5D")
}

struct DiscoveredBand: Identifiable {
    let id: UUID
    let name: String
    var rssi: Int
    let peripheral: CBPeripheral
}

struct OutgoingNotification {
    /// Nome do app de origem, por exemplo "WhatsApp".
    var app: String
    var title: String
    var body: String
    var created = Date()
    /// A pulseira oferece as frases prontas como resposta.
    var canReply = false
    /// Sem abrir na tela: só entra na lista de avisos.
    var popup = true
}

final class BandManager: NSObject, ObservableObject {
    static let shared = BandManager()

    enum Phase {
        case bluetoothOff, unauthorized, noBand, scanning, connecting, discovering, handshake, settingUp, ready

        var label: String {
            switch self {
            case .bluetoothOff: return "Bluetooth desligado"
            case .unauthorized: return "Sem permissão de Bluetooth"
            case .noBand: return "Nenhuma pulseira conectada"
            case .scanning: return "Procurando"
            case .connecting: return "Esperando a pulseira"
            case .discovering, .handshake, .settingUp: return "Conectando"
            case .ready: return "Conectada"
            }
        }
    }

    enum Delivery {
        case shown, refused, unconfirmed, waiting, expired

        var label: String {
            switch self {
            case .shown: return "Apareceu na pulseira"
            case .refused: return "A pulseira recusou o aviso"
            case .unconfirmed: return "Enviado, sem confirmação da pulseira"
            case .waiting: return "Pulseira fora de alcance. O app tenta por 2 minutos"
            case .expired: return "A pulseira não conectou em 2 minutos"
            }
        }
    }

    @Published private(set) var phase: Phase = .noBand
    @Published private(set) var discovered: [DiscoveredBand] = []
    @Published private(set) var bandName: String?
    @Published private(set) var softwareVersion: String?
    @Published private(set) var battery: BatteryCodec.Reading?

    var isReady: Bool { phase == .ready && notificationsReady }
    var hasSavedBand: Bool { savedPeripheralId != nil }

    // Música: quem cuida é o MusicController. Sempre chamados na fila principal.
    var onMediaMessage: ([UInt8]) -> Void = { _ in }
    /// Agenda, mostradores, clima e achar o celular: cada um escuta o seu serviço.
    var listeners: [Int: ([UInt8]) -> Void] = [:]
    var readyActions: [() -> Void] = []
    /// A cada mensagem da pulseira, de qualquer serviço.
    var activityActions: [() -> Void] = []
    var onSessionReady: () -> Void = {}
    var onSessionLost: () -> Void = {}
    /// Uma frase pronta escolhida na pulseira.
    var onReply: (String) -> Void = { _ in }
    /// A pessoa apagou avisos na pulseira.
    var onNotificationsRemoved: () -> Void = {}

    // MARK: Estado

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withResponse
    /// Muda a cada conexão, para descartar esperas da conexão anterior.
    private var generation = 0
    private var subscribeAttempts = 0

    private let reassembler = SapReassembler()
    private var transportMtu = 0
    private var sapReady = false
    private var gotSapReply = false
    private var notificationsReady = false
    private var assumedSession = false

    private enum SetupStage { case idle, waitInfo, waitDevice, waitSettings, waitAgreement, complete }
    private var setupStage: SetupStage = .idle

    private var writeQueue: [[UInt8]] = []
    private var writeBusy = false
    private var writeToken = 0

    private var outbox: [(OutgoingNotification, (Delivery) -> Void)] = []
    private var ackHandlers: [Int32: (Delivery) -> Void] = [:]

    private let icons = NotificationIconStore.shared
    private var iconFormat = 0
    private var syncedIcons = Set<String>()
    private let iconSender = NotificationIconSender()

    private var callRinging = false
    private var lastCaller = ""

    private let log = Logbook.shared
    private let defaults = UserDefaults.standard
    private let background = MainActor.assumeIsolated { BackgroundTime() }
    private var connectedAt: Date?

    private var savedPeripheralId: UUID? {
        get { defaults.string(forKey: "band.peripheralId").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "band.peripheralId") }
    }

    private var storedTransportMtu: Int {
        get { defaults.integer(forKey: "band.transportMtu") }
        set { defaults.set(newValue, forKey: "band.transportMtu") }
    }

    private func nextNotificationSequence() -> Int32 {
        var value = Int32(truncatingIfNeeded: defaults.integer(forKey: "band.notificationSequence"))
        value = value <= 0 || value >= Int32.max - 1 ? 1 : value + 1
        defaults.set(Int(value), forKey: "band.notificationSequence")
        return value
    }

    override init() {
        super.init()
        icons.iconDidChange = { [weak self] url in self?.syncedIcons.remove(url) }
        bandName = defaults.string(forKey: "band.name")
        softwareVersion = defaults.string(forKey: "band.softwareVersion")
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "MeuFit3Central",
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
        let center = NotificationCenter.default
        for name in [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.syncTime() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.requestBattery()
        }
    }

    // MARK: Escolher a pulseira

    func startScan() {
        guard central.state == .poweredOn else { return }
        discovered = []
        // Uma pulseira já ligada ao iPhone pode não se anunciar.
        for p in central.retrieveConnectedPeripherals(withServices: [BandUUID.service]) {
            discovered.append(DiscoveredBand(id: p.identifier, name: p.name ?? "Galaxy Fit3", rssi: 0, peripheral: p))
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        if peripheral == nil { phase = .scanning }
        log.add("Procurando pulseiras")
    }

    func stopScan() {
        if central.isScanning { central.stopScan() }
        if phase == .scanning { phase = hasSavedBand ? .connecting : .noBand }
    }

    func choose(_ band: DiscoveredBand) {
        stopScan()
        disconnect(forget: true)
        savedPeripheralId = band.id
        bandName = band.name
        defaults.set(band.name, forKey: "band.name")
        storedTransportMtu = 0
        log.add("Escolhida: \(band.name)")
        connect(band.peripheral)
    }

    func forgetBand() {
        disconnect(forget: true)
        savedPeripheralId = nil
        bandName = nil
        softwareVersion = nil
        battery = nil
        storedTransportMtu = 0
        defaults.removeObject(forKey: "band.name")
        defaults.removeObject(forKey: "band.softwareVersion")
        phase = central.state == .poweredOn ? .noBand : .bluetoothOff
        log.add("Pulseira esquecida")
    }

    func reconnect() {
        guard let p = peripheral ?? savedPeripheral() else { return }
        log.add("Reconectando a pedido")
        disconnect(forget: false)
        connect(p)
    }

    func syncTime() {
        guard sapReady else { return }
        send(service: SapService.oobe, OobeCodec.initSettingsRequest(
            date: Date(), timeZone: .current, localeId: localeId, hour24: uses24HourClock))
    }

    func requestBattery() {
        guard sapReady else { return }
        send(service: SapService.settings, BatteryCodec.request)
    }

    // MARK: Avisos (serviço 7)

    /// Envia ou guarda por até 2 minutos, se a pulseira estiver fora de alcance.
    func enqueue(_ notification: OutgoingNotification, completion: @escaping (Delivery) -> Void = { _ in }) {
        outbox.removeAll { item in
            let expired = Date().timeIntervalSince(item.0.created) > 120
            if expired { item.1(.expired) }
            return expired
        }
        if outbox.count >= 20 { outbox.removeFirst().1(.expired) }
        outbox.append((notification, completion))
        if isReady {
            flushOutbox()
        } else {
            log.add("Aviso na fila até a pulseira conectar")
            ensureConnecting()
        }
    }

    /// Para o app Atalhos: espera a entrega e devolve o resultado.
    @MainActor
    func deliver(_ notification: OutgoingNotification, timeout: TimeInterval = 25) async -> Delivery {
        await withCheckedContinuation { (continuation: CheckedContinuation<Delivery, Never>) in
            var finished = false
            func finish(_ result: Delivery) {
                guard !finished else { return }
                finished = true
                continuation.resume(returning: result)
            }
            enqueue(notification) { finish($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(.waiting) }
        }
    }

    private func show(_ n: OutgoingNotification, completion: @escaping (Delivery) -> Void) {
        let sequence = nextNotificationSequence()
        let identity = icons.identity(name: n.app)
        var iconURL: String?
        var inlineIcon: [UInt8]?
        var iconIsNew = false
        if [2, 3, 5].contains(iconFormat) {
            // A pulseira pede a imagem sozinha (mensagem 3) quando precisa dela.
            iconURL = identity.iconURL
            iconIsNew = syncedIcons.insert(identity.iconURL).inserted
        } else if iconFormat == 1 {
            inlineIcon = NotificationIconCodec.encode(rgba: icons.rgba(for: identity, size: 35), size: 35, format: 1)
        }
        // A pulseira junta os avisos por app e mostra o título do primeiro para o grupo todo. Por
        // isso o título é o nome do app, e quem mandou vai no começo do texto.
        let sender = n.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = n.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if sender.isEmpty || sender == identity.name || body.hasPrefix(sender) { text = body }
        else { text = body.isEmpty ? sender : "\(sender): \(body)" }
        send(service: SapService.notifications, NotificationCodec.newNotification(
            sequence: sequence, title: identity.name, text: text, appName: identity.name,
            packageName: identity.packageName, when: n.created, appId: identity.appId, popup: n.popup, category: identity.category, canReply: n.canReply,
            iconUrl: iconURL, iconBinary: inlineIcon, iconNewlyAdded: iconIsNew))
        sentNotifications.append((sequence, identity.name.lowercased()))

        ackHandlers[sequence] = { [weak self] result in
            self?.log.add("Aviso \(sequence) de \(identity.name): \(result.label)")
            completion(result)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.ackHandlers.removeValue(forKey: sequence)?(.unconfirmed)
        }
    }

    private func flushOutbox() {
        guard isReady, !outbox.isEmpty else { return }
        let pending = outbox
        outbox.removeAll()
        for (n, completion) in pending { show(n, completion: completion) }
    }

    /// Avisos que estão na pulseira, do mais antigo ao mais novo. Guardados entre aberturas do app.
    private var sentNotifications: [(sequence: Int32, app: String)] {
        get {
            (defaults.array(forKey: "notify.sent") as? [[String: Any]] ?? []).compactMap { item in
                guard let s = item["s"] as? Int, let a = item["a"] as? String else { return nil }
                return (Int32(truncatingIfNeeded: s), a)
            }
        }
        set {
            defaults.set(newValue.suffix(200).map { ["s": Int($0.sequence), "a": $0.app] as [String: Any] }, forKey: "notify.sent")
        }
    }

    func hasNotification(app: String) -> Bool { sentNotifications.contains { $0.app == app.lowercased() } }

    /// Tira da pulseira os avisos de um app, ou todos com nil. Apaga um por um: o comando "limpar
    /// tudo" sozinho não teve efeito numa Fit3 real. Devolve quantos foram apagados.
    @discardableResult
    func clearNotifications(app: String?) -> Int {
        guard isReady else { return 0 }
        let key = NotificationIconStore.clean(app)?.lowercased()
        let matching = sentNotifications.filter { key == nil || $0.app == key }.map(\.sequence)
        let gen = generation
        for (batch, start) in stride(from: 0, to: matching.count, by: 10).enumerated() {
            let chunk = matching[start..<min(start + 10, matching.count)]
            after(0.1 * Double(batch), gen) { me in
                for s in chunk { me.send(service: SapService.notifications, NotificationCodec.deleteFromMobile(sequence: s)) }
            }
        }
        sentNotifications.removeAll { key == nil || $0.app == key }
        log.add("Limpos da pulseira: \(matching.count) avisos")
        return matching.count
    }

    private func answerIconRequest(url: String, size: Int) {
        var image: [UInt8] = []
        if let identity = icons.identity(forURL: url) {
            image = NotificationIconCodec.encode(rgba: icons.rgba(for: identity, size: size), size: size, format: iconFormat) ?? []
            log.add("A pulseira pediu o ícone de \(identity.name) (\(size) px)")
        }
        let response = NotificationIconCodec.response(url: url, image: image, size: size)
        if !image.isEmpty && response.count > NotificationIconCodec.directLimit {
            handleIconUpdate(iconSender.enqueue(key: url, payload: response))
        } else {
            send(service: SapService.notifications, response)
        }
    }

    private func handleIconUpdate(_ update: NotificationIconSender.Update) {
        if update.acceptedKey != nil { log.add("Ícone recebido pela pulseira") }
        if let key = update.failedKey {
            log.add("O ícone não foi aceito")
            syncedIcons.remove(key)
        }
        guard let batch = update.batch else { return }
        for packet in batch.packets { send(service: SapService.notifications, packet, logged: false) }
        after(45, generation) { me in
            guard me.iconSender.isCurrent(batch.version) else { return }
            me.handleIconUpdate(me.iconSender.timeout(batch.version))
        }
    }

    // MARK: Chamadas (serviço 3)

    /// Faz a pulseira tocar até `endCall`.
    func startRinging(name: String) {
        guard sapReady else { return }
        lastCaller = name
        callRinging = true
        send(service: SapService.call, CallCodec.enableNotification(true))
        send(service: SapService.call, CallCodec.contactPacket(name: name, number: ""))
        send(service: SapService.call, CallCodec.state(.ringing))
    }

    /// Uma chamada não atendida deixa um aviso de chamada perdida.
    func endCall(answered: Bool) {
        guard callRinging else { return }
        callRinging = false
        guard sapReady else { return }
        let gen = generation
        if answered {
            send(service: SapService.call, CallCodec.state(.offhook))
            after(2, gen) { $0.send(service: SapService.call, CallCodec.state(.idle)) }
        } else {
            send(service: SapService.call, CallCodec.state(.idle))
            let name = lastCaller
            after(2, gen) { $0.send(service: SapService.call, CallCodec.missedCallPacket(name: name, number: "")) }
        }
    }

    private func handleCallAction(_ action: CallCodec.BandAction) {
        log.add("Botão de chamada na pulseira: \(action)")
        switch action {
        case .reject, .rejectWithMessage:
            // O iOS não deixa apps recusarem chamadas: só paramos a pulseira.
            guard callRinging else { return }
            callRinging = false
            send(service: SapService.call, CallCodec.state(.idle))
        default:
            break
        }
    }

    // MARK: Música (serviço 9)

    func sendMedia(_ message: [UInt8]) {
        guard setupStage == .complete else { return }
        send(service: SapService.media, message)
    }

    func send(to service: Int, _ message: [UInt8]) {
        guard setupStage == .complete else { return }
        send(service: service, message)
    }

    // MARK: Conexão

    private func savedPeripheral() -> CBPeripheral? {
        guard let id = savedPeripheralId else { return nil }
        return central.retrievePeripherals(withIdentifiers: [id]).first
    }

    private func ensureConnecting() {
        guard central.state == .poweredOn else { return }
        if let p = peripheral {
            if p.state == .disconnected { connect(p) }
        } else if let p = savedPeripheral() {
            connect(p)
        }
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        phase = .connecting
        // No iOS este pedido não vence, nem em segundo plano: completa quando a pulseira voltar.
        central.connect(p, options: nil)
        log.add("Conectando a \(p.name ?? "pulseira")")
    }

    private func resetSession() {
        let wasComplete = setupStage == .complete
        generation += 1
        reassembler.reset()
        transportMtu = 0
        sapReady = false
        gotSapReply = false
        notificationsReady = false
        assumedSession = false
        setupStage = .idle
        writeQueue.removeAll()
        writeBusy = false
        writeToken += 1
        subscribeAttempts = 0
        callRinging = false
        syncedIcons.removeAll()
        iconSender.reset()
        let handlers = ackHandlers.values
        ackHandlers.removeAll()
        for handler in handlers { handler(.unconfirmed) }
        if wasComplete { onSessionLost() }
    }

    private func disconnect(forget: Bool) {
        resetSession()
        if let p = peripheral, p.state != .disconnected { central.cancelPeripheralConnection(p) }
        writeChar = nil
        notifyChar = nil
        if forget { peripheral = nil }
    }

    /// Algo deu errado: derruba a conexão, e `didDisconnect` conecta de novo.
    private func fail(_ reason: String) {
        log.add("\(reason). Reconectando", keep: true)
        guard let p = peripheral else { return }
        resetSession()
        central.cancelPeripheralConnection(p)
    }

    // MARK: Transporte SAP

    /// Prefere quadros que cabem num pacote, como o app do Android.
    private func maxFrameLength(_ p: CBPeripheral) -> Int {
        let single = p.maximumWriteValueLength(for: .withoutResponse)
        return single >= 100 ? single : p.maximumWriteValueLength(for: writeType)
    }

    private func send(service: Int, _ message: [UInt8], logged: Bool = true) {
        guard sapReady, let p = peripheral else { return }
        stayAwake()
        do {
            let frames = try SapCodec.encodeMessage(service: service, message: message,
                                                    transportMtu: transportMtu, maxFrame: maxFrameLength(p))
            if logged { log.add("→ \(SapService.name(service)) \(preview(message))") }
            writeQueue.append(contentsOf: frames)
            pump()
        } catch {
            log.add("Falha ao montar a mensagem: \(error)")
        }
    }

    private func pump() {
        guard !writeBusy, !writeQueue.isEmpty, let p = peripheral, let c = writeChar, p.state == .connected else { return }
        if writeType == .withoutResponse && !p.canSendWriteWithoutResponse { return }
        let bytes = writeQueue.removeFirst()
        writeBusy = true
        writeToken += 1
        let token = writeToken
        p.writeValue(Data(bytes), for: c, type: writeType)
        if writeType == .withResponse {
            after(8, generation) { me in
                if me.writeBusy, me.writeToken == token { me.fail("A pulseira não confirmou o envio") }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.writeBusy, self.writeToken == token else { return }
            self.writeBusy = false
            self.pump()
        }
    }

    private func handleIncoming(_ data: [UInt8]) {
        stayAwake()
        if SapCodec.isCapabilityRequest(data) {
            handleCapability(data)
            return
        }
        guard let fragment = try? SapCodec.decodeFrame(data) else {
            log.add("← ilegível \(preview(data))")
            return
        }
        guard let (service, message) = reassembler.push(fragment) else { return }
        gotSapReply = true
        log.add("← \(SapService.name(service)) \(preview(message))")

        switch service {
        case SapService.oobe:
            if handleSetupReply(message) { return }
            if message.first == 0x41, let v = SapCodec.findSoftwareVersion(message) { setSoftwareVersion(v) }
        case SapService.settings:
            if let reading = BatteryCodec.parse(message) { battery = reading }
        case SapService.notifications:
            handleNotification(message)
        case SapService.call:
            if let action = CallCodec.parseBandAction(message) { handleCallAction(action) }
        case SapService.media:
            onMediaMessage(message)
        default:
            listeners[service]?(message)
        }
        activityActions.forEach { $0() }
    }

    private func handleNotification(_ message: [UInt8]) {
        if message.first == 62 {
            handleIconUpdate(iconSender.acknowledge(message))
        } else if let capability = NotificationIconCodec.parseCapability(message) {
            iconFormat = capability.format
            log.add("Ícones: formato \(capability.format), tamanhos \(capability.sizes)")
            markNotificationsReady()
        } else if let ack = NotificationCodec.parseAck(message) {
            ackHandlers.removeValue(forKey: ack.sequence)?(ack.accepted ? .shown : .refused)
        } else if let command = NotificationCodec.parseBandCommand(message) {
            switch command {
            case .deleted(let sequence):
                sentNotifications.removeAll { $0.sequence == sequence }
                onNotificationsRemoved()
            case .clearedAll:
                sentNotifications = []
                onNotificationsRemoved()
            case .reply(_, let text): onReply(text)
            }
        } else if let request = NotificationIconCodec.parseRequest(message) {
            answerIconRequest(url: request.url, size: request.size)
        }
    }

    private func handleCapability(_ data: [UInt8]) {
        guard let mtu = try? SapCodec.negotiatedTransportMtu(data), (15...500).contains(mtu),
              let response = try? SapCodec.capabilityResponse(data) else {
            fail("Apresentação inválida da pulseira")
            return
        }
        let maxWrite = peripheral?.maximumWriteValueLength(for: writeType) ?? 0
        log.add("Pulseira se apresentou (MTU \(mtu), escrita até \(maxWrite))")
        guard maxWrite >= response.count else {
            fail("Pacotes pequenos demais (\(maxWrite) de \(response.count))")
            return
        }
        transportMtu = mtu
        storedTransportMtu = mtu
        sapReady = true
        assumedSession = false
        writeQueue.append(response) // resposta crua, sem quadro SAP
        pump()
        phase = .settingUp
        let gen = generation
        after(0.22, gen) { $0.startSetup() }
        after(0.65, gen) { $0.requestNotificationCapability(attempt: 0) }
    }

    // MARK: Configuração a cada conexão: informações, aparelho, hora e idioma, aceite

    private func startSetup() {
        guard sapReady, setupStage == .idle || setupStage == .complete else { return }
        advance(.waitInfo)
        send(service: SapService.oobe, SapCodec.watchInfoRequest)
    }

    private func advance(_ stage: SetupStage) {
        setupStage = stage
        guard stage != .complete && stage != .idle else { return }
        after(15, generation) { me in
            guard me.setupStage == stage else { return }
            me.log.add("Sem resposta na etapa \(stage)")
            me.setupStage = .idle
            if me.assumedSession && !me.gotSapReply {
                me.fail("A conexão antiga não respondeu")
            } else {
                me.setupFinished()
            }
        }
    }

    private func handleSetupReply(_ message: [UInt8]) -> Bool {
        guard let id = OobeCodec.responseId(message) else { return false }
        switch (setupStage, id) {
        case (.waitInfo, 1):
            if let v = SapCodec.findSoftwareVersion(message) { setSoftwareVersion(v) }
            advance(.waitDevice)
            send(service: SapService.oobe, OobeCodec.deviceStatusRequest)
        case (.waitDevice, 2):
            advance(.waitSettings)
            syncTime()
        case (.waitSettings, 3):
            advance(.waitAgreement)
            send(service: SapService.oobe, OobeCodec.userAgreementRequest)
        case (.waitAgreement, 4):
            advance(.complete)
            setupFinished()
        default:
            return false
        }
        return true
    }

    private func setupFinished() {
        log.add("Pulseira pronta", keep: true)
        setupStage = .complete
        phase = .ready
        send(service: SapService.settings, SettingsCodec.languagePacket(localeId: localeId))
        send(service: SapService.call, CallCodec.enableNotification(true))
        let gen = generation
        after(0.3, gen) { $0.requestBattery() }
        after(0.9, gen) { $0.onSessionReady() }
        after(2, gen) { me in me.readyActions.forEach { $0() } }
        flushOutbox()
    }

    private func requestNotificationCapability(attempt: Int) {
        guard sapReady, !notificationsReady else { return }
        if attempt >= 3 {
            markNotificationsReady()
            return
        }
        send(service: SapService.notifications, NotificationCodec.iconCapabilityRequest)
        after(3, generation) { $0.requestNotificationCapability(attempt: attempt + 1) }
    }

    private func markNotificationsReady() {
        guard !notificationsReady else { return }
        objectWillChange.send()
        notificationsReady = true
        flushOutbox()
    }

    private func setSoftwareVersion(_ v: String) {
        softwareVersion = v
        defaults.set(v, forKey: "band.softwareVersion")
    }

    // MARK: Auxiliares

    /// Só vale para a conexão atual, e só conta o tempo com o app acordado.
    private func after(_ seconds: TimeInterval, _ gen: Int, _ work: @escaping (BandManager) -> Void) {
        let step = AwakeWait.step(seconds)
        let start = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + step) { [weak self] in
            guard let self, self.generation == gen else { return }
            let left = AwakeWait.remaining(seconds, step: step, took: Date().timeIntervalSince(start))
            if left > 0.01 { self.after(left, gen, work) } else { work(self) }
        }
    }

    /// Pede ao iOS uns segundos antes de congelar o app, para a troca com a pulseira terminar.
    private func stayAwake() { MainActor.assumeIsolated { background.extend(seconds: 10) } }

    private func preview(_ bytes: [UInt8]) -> String {
        bytes.count > 48 ? Array(bytes.prefix(48)).hex + "… (\(bytes.count) bytes)" : bytes.hex
    }

    private var localeId: Int { BandLanguages.localeId(forLanguageTag: Locale.preferredLanguages.first ?? "pt-BR") }

    private var uses24HourClock: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
    }

    #if DEBUG
    /// Só para as capturas de tela no simulador, que não tem Bluetooth.
    func showDemo() {
        bandName = "Galaxy Fit3 (A1B2)"
        softwareVersion = "R390XXU1AXK1"
        battery = BatteryCodec.Reading(percent: 82, charging: false)
        notificationsReady = true
        phase = .ready
    }
    #endif
}

// MARK: - CBCentralManagerDelegate

extension BandManager: CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        log.add("Acordado pelo iOS em segundo plano", keep: true)
        if let p = restored.first(where: { $0.identifier == savedPeripheralId }) ?? restored.first {
            peripheral = p
            p.delegate = self
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "demo") != nil { return }
        #endif
        switch central.state {
        case .poweredOn:
            if let p = peripheral {
                if p.state == .connected {
                    phase = .discovering
                    p.discoverServices([BandUUID.service])
                } else {
                    connect(p)
                }
            } else if let p = savedPeripheral() {
                connect(p)
            } else {
                phase = .noBand
            }
        case .unauthorized:
            phase = .unauthorized
        default:
            resetSession()
            phase = .bluetoothOff
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? ""
        guard ["fit3", "galaxy fit", "r390"].contains(where: { name.localizedCaseInsensitiveContains($0) }) else { return }
        if let i = discovered.firstIndex(where: { $0.id == p.identifier }) {
            discovered[i].rssi = RSSI.intValue
        } else {
            discovered.append(DiscoveredBand(id: p.identifier, name: name, rssi: RSSI.intValue, peripheral: p))
            log.add("Encontrada: \(name)")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        log.add("Bluetooth conectado", keep: true)
        connectedAt = Date()
        stayAwake()
        resetSession()
        phase = .discovering
        p.discoverServices([BandUUID.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log.add("Falha ao conectar: \(error?.localizedDescription ?? "sem detalhe")")
        resetSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.peripheral === p else { return }
            self.connect(p)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        let lasted = connectedAt.map { " depois de \(Int(Date().timeIntervalSince($0))) s" } ?? ""
        log.add("Bluetooth desconectado\(lasted)" + (error.map { ": \($0.localizedDescription)" } ?? ""), keep: true)
        connectedAt = nil
        stayAwake()
        // Um pedido antigo pode terminar depois de a pessoa escolher outra pulseira.
        guard peripheral === p else { return }
        resetSession()
        writeChar = nil
        notifyChar = nil
        connect(p)
    }
}

// MARK: - CBPeripheralDelegate

extension BandManager: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { fail("Erro ao ler os serviços: \(error.localizedDescription)"); return }
        guard let sap = p.services?.first(where: { $0.uuid == BandUUID.service }) else {
            log.add("Este aparelho não tem o serviço da Galaxy Fit3")
            return
        }
        p.discoverCharacteristics([BandUUID.notify, BandUUID.write], for: sap)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { fail("Erro ao ler o serviço: \(error.localizedDescription)"); return }
        let chars = service.characteristics ?? []
        guard let notify = chars.first(where: { $0.uuid == BandUUID.notify }),
              let write = chars.first(where: { $0.uuid == BandUUID.write }) else {
            log.add("Faltam canais no serviço da pulseira")
            return
        }
        notifyChar = notify
        writeChar = write
        writeType = write.properties.contains(.write) ? .withResponse : .withoutResponse
        if notify.isNotifying && storedTransportMtu > 0 {
            // O iOS restaurou uma conexão viva: a pulseira não se apresenta de novo.
            assumeExistingSession()
        } else {
            p.setNotifyValue(true, for: notify)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if let error {
            // Costuma ser o iOS ainda pareando: tenta de novo em seguida.
            log.add("Ainda sem acesso: \(error.localizedDescription)")
            subscribeAttempts += 1
            if subscribeAttempts <= 3 {
                after(3, generation) { me in
                    guard let c = me.notifyChar, p.state == .connected, !c.isNotifying else { return }
                    p.setNotifyValue(true, for: c)
                }
            }
            return
        }
        guard c.uuid == BandUUID.notify, c.isNotifying else { return }
        phase = .handshake
        let gen = generation
        after(6, gen) { me in
            guard !me.sapReady else { return }
            if me.storedTransportMtu > 0 {
                me.assumeExistingSession()
            } else {
                me.after(9, gen) { me in
                    if !me.sapReady { me.fail("A pulseira não se apresentou") }
                }
            }
        }
    }

    private func assumeExistingSession() {
        guard !sapReady else { return }
        transportMtu = storedTransportMtu
        sapReady = true
        assumedSession = true
        phase = .settingUp
        log.add("Aproveitando a conexão anterior (MTU \(transportMtu))")
        startSetup()
        requestNotificationCapability(attempt: 0)
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard error == nil, c.uuid == BandUUID.notify, let value = c.value else { return }
        handleIncoming([UInt8](value))
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if let error { fail("Falha no envio: \(error.localizedDescription)"); return }
        writeBusy = false
        pump()
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        if !writeBusy { pump() }
    }
}
