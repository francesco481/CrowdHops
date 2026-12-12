import Foundation
import CoreBluetooth
import Darwin

final class Collector: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let service = CBUUID(string: "4d534800-759b-4b6c-a475-6a6f66666c31")
    private let controlID = CBUUID(string: "4d534801-759b-4b6c-a475-6a6f66666c31")
    private let dataID = CBUUID(string: "4d534802-759b-4b6c-a475-6a6f66666c31")
    private var central: CBCentralManager!
    private var candidates: [CBPeripheral] = []
    private var phone: CBPeripheral?
    private var control: CBCharacteristic?
    private var timer: Timer?
    private var awaitingWrite = false
    private var notification: Data?
    private var pending = false
    private let transfer: Transfer
    private var lockFD: Int32 = -1

    init(directory: URL) throws {
        transfer = Transfer(directory: directory)
        super.init()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        lockFD = open(directory.appendingPathComponent(".collector-lock").path, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { throw TransferError.storage }
        deadline(20)
        central = CBCentralManager(delegate: self, queue: nil)
    }

    private func deadline(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.finish("Timp de așteptare depășit. Repornește colectarea după autorizare.", 1)
        }
    }

    private func finish(_ message: String, _ code: Int32) -> Never {
        central?.stopScan()
        if let phone { central?.cancelPeripheralConnection(phone) }
        print(message)
        print("Octeți telemetrie GATT în această încercare — TX \(transfer.sentBytes), RX \(transfer.receivedBytes).")
        exit(code)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .unknown, .resetting: return
        case .poweredOn:
            guard phone == nil else { return }
            central.scanForPeripherals(withServices: [service])
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.select() }
        default: finish("Bluetooth oprit, indisponibil sau fără permisiune.", 1)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if !candidates.contains(peripheral) { candidates.append(peripheral) }
    }

    private func select() {
        central.stopScan()
        guard candidates.count == 1, let selected = candidates.first else {
            finish("Activează exportul pe exact un telefon și încearcă din nou.", 1)
        }
        phone = selected
        candidates.removeAll()
        selected.delegate = self
        deadline(90)
        central.connect(selected)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        finish("Conectarea Bluetooth a eșuat.", 1)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        finish("Conexiune întreruptă. Reautorizează același snapshot pentru reluare.", 1)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let match = peripheral.services?.first(where: { $0.uuid == service })
        else { finish("Serviciul de export este indisponibil.", 1) }
        peripheral.discoverCharacteristics([controlID, dataID], for: match)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil,
              let writer = service.characteristics?.first(where: { $0.uuid == controlID }),
              let reader = service.characteristics?.first(where: { $0.uuid == dataID }),
              writer.properties.contains(.write),
              reader.properties.contains(.notify) || reader.properties.contains(.notifyEncryptionRequired),
              peripheral.maximumWriteValueLength(for: .withResponse) >= 7
        else { finish("Caracteristicile GATT nu corespund contractului v1.", 1) }
        control = writer
        peripheral.setNotifyValue(true, for: reader)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == dataID, error == nil, characteristic.isNotifying
        else { finish("Abonamentul GATT a fost refuzat.", 1) }
        send(timeout: 90)
    }

    private func send(timeout: TimeInterval = 15) {
        guard let phone, let control else { finish("Control indisponibil.", 1) }
        do {
            notification = nil
            awaitingWrite = true
            pending = true
            deadline(timeout)
            phone.writeValue(try transfer.next(), for: control, type: .withResponse)
        } catch { finish("Nu s-a putut pregăti cererea.", 1) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard pending, awaitingWrite, characteristic.uuid == controlID, error == nil
        else { finish("Scrierea GATT a fost refuzată.", 1) }
        awaitingWrite = false
        advance()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard pending, notification == nil, characteristic.uuid == dataID, error == nil, let value = characteristic.value
        else { finish("Notificare GATT neașteptată.", 1) }
        notification = value
        advance()
    }

    private func advance() {
        guard !awaitingWrite, let notification else { return }
        pending = false
        do {
            if try transfer.receive(notification) { finish("Snapshot verificat, publicat și confirmat.", 0) }
            send()
        } catch { finish("Transfer respins — cadru, manifest, integritate, acces sau stocare.", 1) }
    }
}

@main
struct Main {
    static func main() throws {
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--collect" else {
            print("Utilizare: Collector --collect DIRECTOR. Activează exportul pe un singur telefon asociat.")
            exit(2)
        }
        print("Confirmă colectarea pe Mac tastând DA, apoi autorizează exportul pe telefon.")
        guard readLine() == "DA" else { exit(2) }
        umask(0o077)
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        do {
            let collector = try Collector(directory: directory)
            withExtendedLifetime(collector) { RunLoop.main.run() }
        } catch {
            print("Directorul de colectare nu este accesibil sau colectarea este deja activă.")
            exit(1)
        }
    }
}
