import CoreBluetooth
import Foundation
import IndoorAirMapperCore
import Observation

/// Task 82: the Aranet4 over Core Bluetooth. Scanning reads the current reading out of each
/// sensor's advertisement (no connection); "Fetch history" connects to one sensor, reads the
/// count, the interval and the age of its log, asks for each parameter and reads the chunks
/// (`AranetHistory`), then disconnects. Nothing here touches the AR session: Core Bluetooth is
/// its own radio, and the rule when to listen is `AranetScanRules`.
///
/// The central manager is made on the first start, because making it is what asks the person
/// for Bluetooth. Every callback arrives on the main queue (`queue: nil`).
@MainActor @Observable final class AranetScanner: NSObject, CO2SensorScanning {
    private(set) var access: CO2SensorAccess = .unknown
    private(set) var sensorsInRange: [CO2SensorInRange] = []
    @ObservationIgnored var onAdvertisement: ((CO2SensorInRange) -> Void)?
    /// Task b85: set by the download as chunks arrive, nil when no log is being read.
    private(set) var logProgress: CO2LogProgress?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var wantsScanning = false
    @ObservationIgnored private var peripherals: [String: CBPeripheral] = [:]
    @ObservationIgnored private var download: AranetHistoryDownload?
    /// Audit CO2UI-3: connections closed whose goodbye hasn't come yet, so it can't end the next download.
    @ObservationIgnored private var closing = AranetClosingConnections()

    static let serviceUUIDs = [CBUUID(string: AranetBluetooth.serviceUUID), CBUUID(string: AranetBluetooth.legacyServiceUUID)]
    /// Sensors not heard for this long leave the list.
    static let keepSeconds: TimeInterval = CO2SensorsInRangeRule.keepSeconds
    /// Audit CO2UI-11: how often the list drops sensors no longer heard.
    static let pruneSeconds: TimeInterval = 30
    @ObservationIgnored private var pruneTask: Task<Void, Never>?

    func startScanning(askingPermission: Bool) {
        wantsScanning = true
        if central == nil {
            guard askingPermission || CBCentralManager.authorization != .notDetermined else { return }
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            AppLog.record("sensor", "bluetooth asked authorization=\(CBCentralManager.authorization.rawValue)")
        }
        scanIfReady()
    }

    func stopScanning() {
        wantsScanning = false
        if central?.isScanning == true { central?.stopScan() }
    }

    /// Audit CO2UI-11: a sensor switched off or carried away sends nothing more, so the list is pruned by age too,
    /// not only when another announcement comes in.
    private func pruneWhileScanning() {
        guard pruneTask == nil else { return }
        pruneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pruneSeconds))
                guard let self else { return }
                let now = Date()
                let current = self.sensorsInRange.filter { CO2SensorsInRangeRule.isCurrent(seenAt: $0.seenAt, now: now, radioIsOn: self.access == .ready) }
                if current.count != self.sensorsInRange.count { self.sensorsInRange = current }
            }
        }
    }

    private func scanIfReady() {
        pruneWhileScanning()
        guard let central, wantsScanning, central.state == .poweredOn, !central.isScanning, download == nil else { return }
        // Duplicates on purpose: every advertisement can carry a newer reading.
        central.scanForPeripherals(withServices: Self.serviceUUIDs, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func fetchHistory(of sensorID: String) async throws -> [CO2Reading] {
        let (session, central, peripheral) = try begin(sensorID)
        defer { end(central, peripheral) }
        return try await session.run(central: central)
    }

    func prepare(_ sensorID: String, keepLog: @MainActor ([CO2Reading]) async throws -> Void) async throws -> AranetSetupOutcome {
        let (session, central, peripheral) = try begin(sensorID)
        defer { end(central, peripheral) }
        return try await session.prepare(central: central, keepLog: keepLog)
    }

    /// One connection to the sensor at a time, the scan paused meanwhile.
    private func begin(_ sensorID: String) throws -> (AranetHistoryDownload, CBCentralManager, CBPeripheral) {
        guard download == nil else { throw CO2SensorError.busy }
        guard let central, central.state == .poweredOn else { throw CO2SensorError.notReady }
        guard let peripheral = peripherals[sensorID] else { throw CO2SensorError.notInRange }
        // The scan slows a connection; it starts again when the work ends.
        if central.isScanning { central.stopScan() }
        let session = AranetHistoryDownload(peripheral: peripheral, sensorID: sensorID)
        session.onProgress = { [weak self] progress in self?.logProgress = progress }
        download = session
        return (session, central, peripheral)
    }

    /// The connection is dropped and the scan goes on.
    private func end(_ central: CBCentralManager, _ peripheral: CBPeripheral) {
        download = nil
        logProgress = nil
        // The system says goodbye only to a connection that was open or opening.
        if peripheral.state == .connected || peripheral.state == .connecting { closing.closed(peripheral.identifier.uuidString) }
        central.cancelPeripheralConnection(peripheral)
        scanIfReady()
    }

    // MARK: The advertisement

    private func noteAdvertisement(_ peripheral: CBPeripheral, _ advertisementData: [String: Any]) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let advertisement = AranetAdvertisement.decode(manufacturerData: data, name: name) else { return }
        // A passive scan can bring no name; the sensor is then named by this iPad's handle for it.
        let sensorName = name ?? AranetBluetooth.aranet4NamePrefix + " " + peripheral.identifier.uuidString.prefix(5)
        peripherals[sensorName] = peripheral
        let now = Date()
        let sensor = CO2SensorInRange(
            name: sensorName, peripheralID: peripheral.identifier.uuidString, reading: advertisement.reading,
            sharesReadings: advertisement.integrationsOn, seenAt: now, firmwareVersion: advertisement.firmwareVersion
        )
        var list = sensorsInRange.filter { $0.name != sensorName && CO2SensorsInRangeRule.isCurrent(seenAt: $0.seenAt, now: now, radioIsOn: true) }
        list.append(sensor)
        sensorsInRange = list.sorted { $0.name < $1.name }
        onAdvertisement?(sensor)
    }

    private func noteState(_ state: CBManagerState) {
        switch state {
        case .poweredOn: access = .ready
        case .poweredOff: access = .off
        case .unauthorized: access = .refused
        case .unsupported: access = .unavailable
        case .resetting, .unknown: access = .unknown
        @unknown default: access = .unknown
        }
        AppLog.record("sensor", "bluetooth state=\(state.rawValue) access=\(access)")
        // Audit CO2UI-11: with the radio off no sensor is in range, and the handles kept are stale after a reset.
        if access != .ready {
            sensorsInRange = []
            peripherals = [:]
        }
        if access == .refused || access == .off {
            AppLog.record("sensor", "refusal: \(access == .off ? "bluetooth is off" : "bluetooth refused for the app")")
        }
        scanIfReady()
    }
}

// `@preconcurrency`: the delegate's requirements are not isolated, the manager calls on the main
// queue (`queue: nil`), and the runtime checks that at each call.
extension AranetScanner: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        noteState(central.state)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        noteAdvertisement(peripheral, advertisementData)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        download?.connected(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        endDownload(after: peripheral, detail: error?.localizedDescription ?? "did not connect")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        endDownload(after: peripheral, detail: error?.localizedDescription ?? "disconnected")
    }

    /// Audit CO2UI-3: only the download's own connection ends it; a closed connection's late goodbye and another
    /// sensor's are let go.
    private func endDownload(after peripheral: CBPeripheral, detail: String) {
        let id = peripheral.identifier.uuidString
        guard closing.callbackEndsTheDownload(from: id, downloading: download?.peripheralID) else {
            AppLog.record("sensor", "bluetooth callback let go peripheral=\(id.prefix(8)): \(detail)")
            return
        }
        download?.failed(CO2SensorError.disconnected, detail: detail)
    }
}

/// One answer awaited from the sensor, with a time limit.
@MainActor
final class AranetAnswer<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, any Error>?
    private var timer: Task<Void, Never>?

    func wait(seconds: TimeInterval) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(CO2SensorError.timedOut))
            }
        }
    }

    func finish(_ result: Result<Value, any Error>) {
        timer?.cancel()
        timer = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

/// Task 140: what `didUpdateNotificationStateFor` said.
struct AranetNotifyState: Sendable {
    var isNotifying: Bool
    var refused: Bool
}

/// One download of a sensor's log, start to end, over one connection.
@MainActor
final class AranetHistoryDownload: NSObject {
    static let answerSeconds: TimeInterval = 15
    static let parameters: [AranetHistoryParameter] = [.co2, .temperature, .humidity, .pressure]
    /// Reads of the V2 characteristic that bring nothing new before the request is made again.
    static let emptyReadsBeforeAsking = 3
    static let askingsPerParameter = 3

    private let peripheral: CBPeripheral
    /// The iPad's handle for the sensor this download talks to.
    var peripheralID: String { peripheral.identifier.uuidString }
    private let sensorID: String
    private var characteristics: [String: CBCharacteristic] = [:]
    private var connection = AranetAnswer<Void>()
    private var discovery = AranetAnswer<Void>()
    private var reads: [String: AranetAnswer<Data>] = [:]
    private var write = AranetAnswer<Void>()
    /// Task b85: told how far the log has got, a few times a second at most; nil when the read is over.
    var onProgress: ((CO2LogProgress?) -> Void)?
    private var lastReportAt = Date.distantPast
    /// Tells the screen what has arrived, at most four times a second, unless `always` (the first and the last).
    private func report(_ history: AranetHistory, always: Bool = false) {
        let now = Date()
        guard always || now.timeIntervalSince(lastReportAt) >= 0.25 else { return }
        lastReportAt = now
        onProgress?(CO2LogProgress(history, parameters: Self.parameters.count))
    }
    private var servicesLeft = 0
    /// V1: the notifications of one parameter, collected until the log is complete.
    private var notifications: [AranetHistoryChunk] = []
    private var notified = AranetAnswer<Void>()
    /// Task 140, V1: the sensor's answers when notifications are asked for, kept until taken in (review 1, M5), and
    /// the wait for the next one.
    private var notifyStates: [AranetNotifyState] = []
    private var subscription = AranetAnswer<Void>()
    private var failure: (CO2SensorError, String)?

    init(peripheral: CBPeripheral, sensorID: String) {
        self.peripheral = peripheral
        self.sensorID = sensorID
    }

    private func connect(_ central: CBCentralManager) async throws {
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
        try await connection.wait(seconds: Self.answerSeconds)
        servicesLeft = 0
        peripheral.discoverServices(AranetScanner.serviceUUIDs)
        try await discovery.wait(seconds: Self.answerSeconds)
    }

    /// Task 89: the client's `set_readings_interval`: the command written with a response, then
    /// the interval read again (seconds) so the caller can check it.
    /// Writes only what the sensor still needs, and reads each setting back. A change of interval
    /// waits for the whole log (`AranetSetup.changeInterval`), over this same connection.
    func prepare(central: CBCentralManager, keepLog: @MainActor ([CO2Reading]) async throws -> Void) async throws -> AranetSetupOutcome {
        AppLog.record("sensor", "setup starts sensor=\(sensorID)")
        try await connect(central)
        var smartHome = AranetSetup.smartHomeIsOn(state: try await read(AranetBluetooth.sensorStateCharacteristic)) ?? false
        let smartHomeBefore = smartHome
        if !smartHome {
            try await writeCommand(AranetSetup.turnOnSmartHome)
            smartHome = AranetSetup.smartHomeIsOn(state: try await read(AranetBluetooth.sensorStateCharacteristic)) ?? false
        }
        let before = Int(try await readUInt16(AranetBluetooth.intervalCharacteristic))
        let change = try await AranetSetup.changeInterval(
            from: before,
            downloadLog: { try await self.downloadLog(wholeOnly: true) },
            keepLog: keepLog,
            writeInterval: {
                try await self.writeCommand(AranetInterval.setToOneMinute)
                return Int(try await self.readUInt16(AranetBluetooth.intervalCharacteristic))
            }
        )
        AppLog.record("sensor", "setup sensor=\(sensorID) smartHomeBefore=\(smartHomeBefore) smartHome=\(smartHome) intervalBefore=\(before) interval=\(change.intervalSeconds)")
        return AranetSetupOutcome(smartHomeOn: smartHome, intervalSeconds: change.intervalSeconds, readingsDownloaded: change.readingsDownloaded, logRefusal: change.refusal)
    }

    func run(central: CBCentralManager) async throws -> [CO2Reading] {
        AppLog.record("sensor", "history fetch starts sensor=\(sensorID)")
        try await connect(central)
        return try await downloadLog(wholeOnly: false)
    }

    /// The log over a connection already made. `wholeOnly`: a download with anything missing is
    /// refused, because the sensor's copy is about to be rearranged. Otherwise a download short on
    /// CO2 is refused (`AranetHistory.canBeKept`).
    private func downloadLog(wholeOnly: Bool) async throws -> [CO2Reading] {
        onProgress?(.starting)
        defer { onProgress?(nil) }
        let total = Int(try await readUInt16(AranetBluetooth.totalReadingsCharacteristic))
        let interval = Int(try await readUInt16(AranetBluetooth.intervalCharacteristic))
        let age = Int(try await readUInt16(AranetBluetooth.secondsSinceUpdateCharacteristic))
        let ageReadAt = Date()
        var history = AranetHistory(totalReadings: total, intervalSeconds: interval, ageSeconds: age)
        let usesV2 = characteristics[AranetBluetooth.historyV2Characteristic] != nil
        AppLog.record("sensor", "history sensor=\(sensorID) total=\(total) interval=\(interval) age=\(age) way=\(usesV2 ? "v2" : "v1")")
        guard total > 0 else { return [] }
        report(history, always: true)
        for parameter in Self.parameters {
            if usesV2 {
                try await downloadV2(parameter, into: &history)
            } else {
                try await downloadV1(parameter, into: &history)
            }
            report(history, always: true)
            AppLog.record("sensor", "history parameter=\(parameter) received=\(history.received(parameter)) of \(total)")
            // Review of task 92, L7: CO2 comes first; a download already short on it is refused now, not after the rest.
            if parameter == .co2, !history.isComplete(.co2) { break }
        }
        // A download short on CO2 isn't kept, so the reading keeps waiting and the iPad asks again (audit H5).
        guard history.canBeKept(wholeOnly: wholeOnly) else {
            AppLog.record("sensor", "history not whole sensor=\(sensorID) total=\(total) co2=\(history.received(.co2)) wholeOnly=\(wholeOnly)")
            throw CO2SensorError.noLog
        }
        return history.entries(now: ageReadAt).map { CO2Reading($0, sensorID: sensorID) }
    }

    /// Writes 0x61 with the parameter, then reads the V2 characteristic chunk after chunk. A chunk
    /// of another parameter or without values is the sensor not ready yet: a short wait, then
    /// again. After three reads that brought nothing new the request is written again from the
    /// first missing index, three times at most.
    private func downloadV2(_ parameter: AranetHistoryParameter, into history: inout AranetHistory) async throws {
        var askings = 0
        while !history.isComplete(parameter), askings < Self.askingsPerParameter {
            askings += 1
            try await writeCommand(AranetHistoryCommand.v2(parameter, start: history.nextStart(parameter)))
            var emptyReads = 0
            while !history.isComplete(parameter), emptyReads < Self.emptyReadsBeforeAsking {
                let data = try await read(AranetBluetooth.historyV2Characteristic)
                guard let chunk = AranetHistoryChunk.decodeV2(data), chunk.parameter == parameter, !chunk.values.isEmpty, history.add(chunk) > 0 else {
                    emptyReads += 1
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }
                emptyReads = 0
                report(history)
            }
        }
    }

    /// Task 140: turns notifications on for the V1 characteristic and waits until the sensor says they are on, then
    /// writes 0x82 with the parameter and the range still missing, and collects the notifications until the log is
    /// complete or they stop. The order, when to ask again and the time limit are `AranetV1LogRead`'s. Only a
    /// disconnect throws; any other end leaves what came to `AranetHistory.canBeKept`.
    private func downloadV1(_ parameter: AranetHistoryParameter, into history: inout AranetHistory) async throws {
        guard let characteristic = characteristics[AranetBluetooth.historyV1Characteristic] else { throw CO2SensorError.noCharacteristic(AranetBluetooth.historyV1Characteristic) }
        if let failure { throw failure.0 }
        var read = AranetV1LogRead(parameter: parameter, totalReadings: history.totalReadings, startedAt: Date())
        // Off again at every end; a connection already gone takes no command.
        defer { if peripheral.state == .connected { peripheral.setNotifyValue(false, for: characteristic) } }
        notifyStates = []
        peripheral.setNotifyValue(true, for: characteristic)
        var step = AranetV1LogRead.Step.wait
        while step == .wait {
            if let late = read.outOfTime(now: Date()) {
                step = late
                break
            }
            // Review 1, M5: an answer that came while the last one was taken in waits in the list.
            if notifyStates.isEmpty {
                if let failure { throw failure.0 }
                subscription = AranetAnswer<Void>()
                do {
                    try await subscription.wait(seconds: min(Self.answerSeconds, read.secondsLeft(now: Date())))
                } catch CO2SensorError.timedOut {
                    step = read.outOfTime(now: Date()) ?? read.subscriptionTimedOut(isNotifyingNow: characteristic.isNotifying, history: history)
                    continue
                } catch {
                    _ = read.disconnected()
                    throw error
                }
            }
            while step == .wait, !notifyStates.isEmpty {
                let state = notifyStates.removeFirst()
                step = read.notificationState(isNotifying: state.isNotifying, refused: state.refused, history: history)
            }
        }
        // Anything that came before the ask isn't this request's.
        notifications = []
        while case .askForLog(let start, let end) = step {
            if let late = read.outOfTime(now: Date()) {
                step = late
                break
            }
            AppLog.record("sensor", "history v1 sensor=\(sensorID) parameter=\(parameter) asking=\(read.askings) start=\(start) end=\(end)")
            try await writeCommand(AranetHistoryCommand.v1(parameter, start: start, end: end))
            step = .wait
            while step == .wait {
                // Review 1, M6: a sensor that keeps sending can't hold the connection past the limit.
                if let late = read.outOfTime(now: Date()) {
                    step = late
                    break
                }
                // A notification that came while the last ones were taken in waits in the list.
                if notifications.isEmpty {
                    if let failure { throw failure.0 }
                    notified = AranetAnswer<Void>()
                    do {
                        try await notified.wait(seconds: min(Self.answerSeconds, read.secondsLeft(now: Date())))
                    } catch CO2SensorError.timedOut {
                        step = read.outOfTime(now: Date()) ?? read.quiet(history)
                        continue
                    } catch {
                        _ = read.disconnected()
                        throw error
                    }
                }
                let pending = notifications
                notifications = []
                // Review 1, M3: the sensor's end-of-log packet among them asks again at once.
                step = read.take(pending, into: &history)
                report(history)
            }
        }
        if case .end(let end) = step {
            AppLog.record("sensor", "history v1 sensor=\(sensorID) parameter=\(parameter) ended: \(end.logLine) askings=\(read.askings)")
            if end.endsTheDownload { throw failure?.0 ?? CO2SensorError.disconnected }
        }
    }

    // MARK: One answer at a time

    private func readUInt16(_ uuid: String) async throws -> UInt16 {
        let data = try await read(uuid)
        let bytes = Array(data)
        guard bytes.count >= 2 else { throw CO2SensorError.noLog }
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }

    private func read(_ uuid: String) async throws -> Data {
        if let failure { throw failure.0 }
        guard let characteristic = characteristics[uuid] else { throw CO2SensorError.noCharacteristic(uuid) }
        let answer = AranetAnswer<Data>()
        reads[uuid] = answer
        peripheral.readValue(for: characteristic)
        return try await answer.wait(seconds: Self.answerSeconds)
    }

    private func writeCommand(_ data: Data) async throws {
        if let failure { throw failure.0 }
        guard let characteristic = characteristics[AranetBluetooth.commandCharacteristic] else { throw CO2SensorError.noCharacteristic(AranetBluetooth.commandCharacteristic) }
        write = AranetAnswer<Void>()
        peripheral.writeValue(data, for: characteristic, type: .withResponse)
        try await write.wait(seconds: Self.answerSeconds)
    }

    func connected(_ peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        connection.finish(.success(()))
    }

    /// The connection is gone: every wait ends with the error, and the fetch reports it.
    func failed(_ error: CO2SensorError, detail: String) {
        failure = (error, detail)
        AppLog.record("sensor", "history refused sensor=\(sensorID): \(detail)")
        connection.finish(.failure(error))
        discovery.finish(.failure(error))
        write.finish(.failure(error))
        notified.finish(.failure(error))
        subscription.finish(.failure(error))
        for answer in reads.values { answer.finish(.failure(error)) }
        reads = [:]
    }

    private func key(_ characteristic: CBCharacteristic) -> String {
        characteristic.uuid.uuidString.lowercased()
    }
}

extension AranetHistoryDownload: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        if let error {
            failed(.noLog, detail: "services: \(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        servicesLeft = services.count
        guard !services.isEmpty else {
            failed(.noLog, detail: "no service")
            return
        }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        for characteristic in service.characteristics ?? [] {
            characteristics[key(characteristic)] = characteristic
        }
        servicesLeft -= 1
        if servicesLeft <= 0 { discovery.finish(.success(())) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        let uuid = key(characteristic)
        if uuid == AranetBluetooth.historyV1Characteristic {
            if let data = characteristic.value, let chunk = AranetHistoryChunk.decodeV1(data) { notifications.append(chunk) }
            notified.finish(.success(()))
            return
        }
        guard let answer = reads.removeValue(forKey: uuid) else { return }
        if let error {
            answer.finish(.failure(CO2SensorError.noLog))
            AppLog.record("sensor", "read refused characteristic=\(uuid): \(error.localizedDescription)")
        } else {
            answer.finish(.success(characteristic.value ?? Data()))
        }
    }

    /// Task 140: the V1 log is asked for only once this says notifications are on.
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard key(characteristic) == AranetBluetooth.historyV1Characteristic else { return }
        if let error { AppLog.record("sensor", "notifications refused characteristic=\(key(characteristic)): \(error.localizedDescription)") }
        notifyStates.append(AranetNotifyState(isNotifying: characteristic.isNotifying, refused: error != nil))
        subscription.finish(.success(()))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        if let error {
            AppLog.record("sensor", "write refused: \(error.localizedDescription)")
            write.finish(.failure(CO2SensorError.noLog))
        } else {
            write.finish(.success(()))
        }
    }
}
