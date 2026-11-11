import CoreData
import CryptoKit
import Foundation

private func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    exit(1)
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fail(message) }
}

private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// 程序化模型：只需要备份流程点名的两个实体的最小形态。
private func makeModel() -> NSManagedObjectModel {
    let transaction = NSEntityDescription()
    transaction.name = "Transaction"
    let amount = NSAttributeDescription()
    amount.name = "amount"
    amount.attributeType = .doubleAttributeType
    let note = NSAttributeDescription()
    note.name = "note"
    note.attributeType = .stringAttributeType
    transaction.properties = [amount, note]

    let source = NSEntityDescription()
    source.name = "QianjiSourceRecord"
    let raw = NSAttributeDescription()
    raw.name = "rawJSON"
    raw.attributeType = .stringAttributeType
    source.properties = [raw]

    let model = NSManagedObjectModel()
    model.entities = [transaction, source]
    return model
}

private func makeContainer(_ model: NSManagedObjectModel, url: URL, attach: Bool) -> NSPersistentContainer {
    let container = NSPersistentContainer(name: "BackupTest", managedObjectModel: model)
    let description = NSPersistentStoreDescription(url: url)
    description.shouldMigrateStoreAutomatically = true
    description.shouldInferMappingModelAutomatically = true
    container.persistentStoreDescriptions = [description]
    if attach {
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { fail("store load failed: \(loadError)") }
    }
    return container
}

let work = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceBackupTest-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

let model = makeModel()
let appSupport = work.appendingPathComponent("Support")
try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
let sourceStoreURL = appSupport.appendingPathComponent("Main.sqlite")
let sourceContainer = makeContainer(model, url: sourceStoreURL, attach: true)

// 准备账单数据
let context = sourceContainer.viewContext
guard let transactionEntity = model.entitiesByName["Transaction"],
      let sourceEntity = model.entitiesByName["QianjiSourceRecord"] else {
    fail("test model entities missing")
}
for index in 0..<3 {
    let transaction = NSManagedObject(entity: transactionEntity, insertInto: context)
    transaction.setValue(Double(index) * 12.5, forKey: "amount")
    transaction.setValue("第\(index)笔", forKey: "note")
}
for index in 0..<2 {
    let record = NSManagedObject(entity: sourceEntity, insertInto: context)
    record.setValue("{\"id\":\(index)}", forKey: "rawJSON")
}
do { try context.save() } catch { fail("save failed: \(error)") }

// 准备辅助文件与偏好
try Data("{\"entries\":[1,2,3]}".utf8).write(to: appSupport.appendingPathComponent("IncomeSavingsLedger.json"))
try Data("{\"startDay\":\"2026-11-04\"}".utf8).write(to: appSupport.appendingPathComponent("DailySavingsState.json"))
let suite = UserDefaults(suiteName: "devicebackup-test-\(UUID().uuidString)")!
suite.set(Int64(275_000), forKey: "dailyMonthlyBudgetCents")
suite.set("住房,水电煤", forKey: "dailyExcludedCategories")
suite.set("2026-11-04", forKey: "incomeDailyBudgetSwitchDay")
suite.set(true, forKey: "showCents")
suite.set(Data("{\"cached\":true}".utf8), forKey: "qianji.categoryCatalog.cache.v1")

// 打包
let packed: DeviceBackup.PackedBackup
do {
    packed = try DeviceBackup.build(
        container: sourceContainer, defaults: suite, appSupport: appSupport,
        appVersion: "0.7.24", build: "42",
        now: Date(timeIntervalSince1970: 1_794_364_800),
        calendar: DeviceBackup.beijingCalendar
    )
} catch { fail("build failed: \(error)") }

check(packed.manifest.schemaVersion == 1, "schema version")
check(packed.manifest.transactions == 3, "transaction count is 3, got \(packed.manifest.transactions)")
check(packed.manifest.sourceRecords == 2, "source record count is 2, got \(packed.manifest.sourceRecords)")
check(packed.manifest.backupDate == "2026-11-11", "backup date uses Beijing day")
check(packed.manifest.files.count == 4, "four files in manifest, got \(packed.manifest.files.count)")
check(packed.manifest.files.contains { $0.name == "Main.sqlite" && $0.bytes > 0 }, "sqlite snapshot present")
check(packed.data != (try? Data(contentsOf: sourceStoreURL)), "payload is compressed")

// 解包
let unpacked: (manifest: DeviceBackup.Manifest, files: [String: Data])
do { unpacked = try DeviceBackup.unpack(packed.data) } catch { fail("unpack failed: \(error)") }
check(unpacked.manifest == packed.manifest, "manifest round trips")
check(unpacked.files["Main.sqlite"] != nil, "sqlite entry present")
check(unpacked.files["IncomeSavingsLedger.json"] != nil, "ledger json entry present")
check(unpacked.files["UserDefaults.json"] != nil, "defaults entry present")

// 坏魔数与损坏负载必须被拦下
do {
    _ = try DeviceBackup.unpack(Data("NOPE".utf8))
    fail("bad magic must throw")
} catch { /* 预期 */ }
do {
    var corrupted = packed.data
    corrupted[corrupted.count - 8] ^= 0xFF
    _ = try DeviceBackup.unpack(corrupted)
    // zlib 可能在解压前就失败；若解压成功则必须落到校验不匹配
    fail("corrupted payload must throw")
} catch { /* 预期：corruptedContainer 或 checksumMismatch */ }

// 恢复到第二个容器
let restoredStoreURL = work.appendingPathComponent("Restored.sqlite")
let restoredContainer = makeContainer(model, url: restoredStoreURL, attach: true)
let restoredSupport = work.appendingPathComponent("RestoredSupport")
try FileManager.default.createDirectory(at: restoredSupport, withIntermediateDirectories: true)
let restoredSuite = UserDefaults(suiteName: "devicebackup-restore-\(UUID().uuidString)")!

do {
    try DeviceBackup.apply(
        entries: unpacked.files, container: restoredContainer,
        defaults: restoredSuite, appSupport: restoredSupport
    )
} catch { fail("apply failed: \(error)") }

let fetch = NSFetchRequest<NSManagedObject>(entityName: "Transaction")
let restoredCount = (try? restoredContainer.viewContext.count(for: fetch)) ?? -1
check(restoredCount == 3, "restored transaction count is 3, got \(restoredCount)")
let restoredLedger = try? Data(contentsOf: restoredSupport.appendingPathComponent("IncomeSavingsLedger.json"))
check(restoredLedger == Data("{\"entries\":[1,2,3]}".utf8), "ledger json restored")
let restoredState = try? Data(contentsOf: restoredSupport.appendingPathComponent("DailySavingsState.json"))
check(restoredState == Data("{\"startDay\":\"2026-11-04\"}".utf8), "savings state restored")
check(restoredSuite.integer(forKey: "dailyMonthlyBudgetCents") == 275_000, "budget cents default restored")
check(restoredSuite.string(forKey: "dailyExcludedCategories") == "住房,水电煤", "excluded categories restored")
check(restoredSuite.bool(forKey: "showCents") == true, "bool default restored")
check(restoredSuite.data(forKey: "qianji.categoryCatalog.cache.v1") == Data("{\"cached\":true}".utf8), "catalog cache restored")

// 恢复后再次打包：行数与辅助文件必须一致（SQLite 字节不保证逐位相同）。
let repacked = try DeviceBackup.build(
    container: restoredContainer, defaults: restoredSuite, appSupport: restoredSupport,
    appVersion: "0.7.24", build: "42",
    now: Date(timeIntervalSince1970: 1_794_364_800),
    calendar: DeviceBackup.beijingCalendar
)
check(repacked.manifest.transactions == packed.manifest.transactions, "re-packed transaction count matches")
check(repacked.manifest.sourceRecords == packed.manifest.sourceRecords, "re-packed source record count matches")
let firstFiles = try DeviceBackup.unpack(packed.data).files
let secondFiles = try DeviceBackup.unpack(repacked.data).files
for name in ["IncomeSavingsLedger.json", "DailySavingsState.json", "UserDefaults.json"] {
    check(firstFiles[name] == secondFiles[name], "\(name) is byte-identical after restore")
}
let restoredFetch = NSFetchRequest<NSManagedObject>(entityName: "QianjiSourceRecord")
check((try? restoredContainer.viewContext.count(for: restoredFetch)) == 2, "restored source records readable")

try? FileManager.default.removeItem(at: work)
print("PASS: device backup pack, unpack, tamper checks and restore")
