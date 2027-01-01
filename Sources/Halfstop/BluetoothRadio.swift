import CoreBluetooth
import HalfstopCore

/// The radio for real lights. It carries orders and events between the library and Apple's Bluetooth, and decides
/// nothing. It logs nothing either, as what it handles identifies the user's lights.
@MainActor final class BluetoothRadio: NSObject, Radio {
    private static let service = CBUUID(string: LightProtocol.service)
    private static let write = CBUUID(string: LightProtocol.write)
    private static let notify = CBUUID(string: LightProtocol.notify)

    var onEvent: ((RadioEvent) -> Void)?
    private var manager: CBCentralManager?
    private var peripherals: [LightID: CBPeripheral] = [:]
    private var inputs: [LightID: CBCharacteristic] = [:]
    /// Lights to connect to that macOS has no record of, until they are heard.
    private var unheard: Set<LightID> = []
    private var isLooking = false

    var access: RadioAccess {
        switch CBCentralManager.authorization {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .declined
        case .allowedAlways: break
        @unknown default: return .declined
        }
        return switch manager?.state {
        case nil, .unauthorized: .allowed
        case .poweredOn: .ready
        case .poweredOff, .unsupported: .off
        default: .starting
        }
    }

    func start() {
        // Halfstop says itself that Bluetooth is off, so macOS need not.
        manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func look() {
        isLooking = true
        settleScan()
    }

    func stopLooking() {
        isLooking = false
        settleScan()
    }

    func connect(_ id: LightID) {
        guard let manager, let uuid = UUID(uuidString: id.value) else { return }
        guard let peripheral = peripherals[id] ?? manager.retrievePeripherals(withIdentifiers: [uuid]).first else {
            unheard.insert(id)
            return settleScan()
        }
        peripherals[id] = peripheral
        peripheral.delegate = self
        manager.connect(peripheral)
    }

    func disconnect(_ id: LightID) {
        unheard.remove(id)
        settleScan()
        inputs[id] = nil
        guard let peripheral = peripherals[id] else { return reportDisconnected(id) }
        let wasConnected = peripheral.state == .connected
        manager?.cancelPeripheralConnection(peripheral)
        // macOS reports the end of a connection, but not of an attempt.
        if !wasConnected { reportDisconnected(id) }
    }

    func send(_ bytes: [UInt8], to id: LightID) {
        guard let peripheral = peripherals[id], let input = inputs[id] else { return }
        // With a response where the light gives one, so that a command that fails is noticed. That ends the connection,
        // and the library makes it anew if it still wants the light.
        peripheral.writeValue(Data(bytes), for: input,
                              type: input.properties.contains(.write) ? .withResponse : .withoutResponse)
    }

    private func reportDisconnected(_ id: LightID) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(.disconnected(id)) }
    }

    /// Every name in range is looked at, because it is not known whether the lights advertise their service. Repeats are
    /// asked for, because the first report of a light can come without its name.
    private func settleScan() {
        guard let manager, manager.state == .poweredOn else { return }
        if isLooking || !unheard.isEmpty {
            guard !manager.isScanning else { return }
            manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if manager.isScanning {
            manager.stopScan()
        }
    }

    private func ended(_ peripheral: CBPeripheral) {
        inputs[peripheral.lightID] = nil
        onEvent?(.disconnected(peripheral.lightID))
    }
}

extension BluetoothRadio: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        if central.state != .poweredOn {
            // macOS forgets its lights when Bluetooth goes off, so they are fetched again.
            peripherals = [:]
            inputs = [:]
            unheard = []
            isLooking = false
        }
        onEvent?(.accessChanged)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let id = peripheral.lightID
        if unheard.remove(id) != nil {
            peripherals[id] = peripheral
            connect(id)
            settleScan()
        }
        guard isLooking, let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
              LightProtocol.isSupported(name: name) else { return }
        // A light being connected to keeps its own entry.
        if peripherals[id] == nil { peripherals[id] = peripheral }
        onEvent?(.found(id, name: name))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        ended(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        ended(peripheral)
    }
}

/// A light counts as connected once it can be written to and heard. One that lacks what is needed is let go.
extension BluetoothRadio: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else { return refuse(peripheral) }
        peripheral.discoverCharacteristics([Self.write, Self.notify], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard let input = service.characteristics?.first(where: {
                  $0.uuid == Self.write && !$0.properties.isDisjoint(with: [.write, .writeWithoutResponse])
              }),
              let output = service.characteristics?.first(where: { $0.uuid == Self.notify }) else { return refuse(peripheral) }
        inputs[peripheral.lightID] = input
        peripheral.setNotifyValue(true, for: output)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: (any Error)?) {
        guard characteristic.isNotifying else { return refuse(peripheral) }
        onEvent?(.connected(peripheral.lightID))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard error == nil, let value = characteristic.value else { return }
        onEvent?(.received(peripheral.lightID, [UInt8](value)))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        if error != nil { refuse(peripheral) }
    }

    /// Ends a connection that is of no use; the library then tries again. An error can also come late, when a new attempt
    /// is under way. That one is left alone, because macOS would not report its end.
    private func refuse(_ peripheral: CBPeripheral) {
        guard peripheral.state == .connected else { return }
        manager?.cancelPeripheralConnection(peripheral)
    }
}

private extension CBPeripheral {
    var lightID: LightID { LightID(identifier.uuidString) }
}
