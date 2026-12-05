import Foundation
import CoreBluetooth

/// BLE central. Receives short encrypted alerts, also while the app is suspended (bluetooth-central mode).
final class BleAlerts: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "7A1D0001-5B1E-4C8A-9D5F-2F6B1C9E4A10")
    private static let alert = CBUUID(string: "7A1D0002-5B1E-4C8A-9D5F-2F6B1C9E4A10")

    var onPacket: ((Data) -> Void)?
    var onState: ((String) -> Void)?
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "ir.dpb.central"])
    }

    func stop() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        central?.stopScan()
        central = nil
        peripheral = nil
        onState?("خاموش")
    }

    private func scan() {
        guard let central, central.state == .poweredOn else { return }
        onState?("در جستجوی درگاه")
        central.scanForPeripherals(withServices: [Self.service])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if let peripheral { central.connect(peripheral) } else { scan() }
        case .poweredOff: onState?("بلوتوث خاموش است")
        case .unauthorized: onState?("مجوز بلوتوث داده نشده")
        default: onState?("در دسترس نیست")
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        peripheral = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first
        peripheral?.delegate = self
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        peripheral = found
        found.delegate = self
        central.stopScan()
        central.connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        peripheral = nil
        scan()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral lost: CBPeripheral, error: Error?) {
        // Android changes its BLE address from time to time, so scan again.
        peripheral = nil
        scan()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        peripheral.services?.forEach { peripheral.discoverCharacteristics([Self.alert], for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        service.characteristics?.filter { $0.uuid == Self.alert }.forEach { peripheral.setNotifyValue(true, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        onState?(characteristic.isNotifying ? "متصل" : "اشتراک ناموفق")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil, let value = characteristic.value { onPacket?(value) }
    }
}
