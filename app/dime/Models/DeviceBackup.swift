import CoreData
import CryptoKit
import Foundation

/// Personal fork: packs the entire ledger into one zlib-compressed TLV container
/// for the daily hub backup. No secrets are ever included; restore reattaches the
/// snapshot through the live coordinator so the store keeps its original options.
enum DeviceBackup {
    static let schemaVersion = 1
    static let manifestFileName = "manifest.json"
    static let containerMagic = Data("MBBK1".utf8)
    /// The hub splits the body into 1.5 MB chunks; stay well inside the 20 MB body cap.
    static let maxPackageBytes = 20 * 1024 * 1024
    /// Budget days are Beijing days; the hub validates the same date shape.
    static let beijingCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    struct Manifest: Codable, Equatable {
        let schemaVersion: Int
        let appVersion: String
        let build: String
        let backupDate: String
        let createdAt: Date
        let transactions: Int
        let sourceRecords: Int
        let files: [FileChecksum]

        struct FileChecksum: Codable, Equatable {
            let name: String
            let bytes: Int
            let sha256: String
        }
    }

    struct PackedBackup {
        let data: Data
        let manifest: Manifest
    }

    enum BackupError: LocalizedError {
        case storeDescriptionMissing
        case coordinatorUnavailable
        case corruptedContainer
        case schemaUnsupported(Int)
        case checksumMismatch(String)
        case manifestMissing
        case packageTooLarge(Int)
        case restoreFailed(String)

        var errorDescription: String? {
            switch self {
            case .storeDescriptionMissing:
                return "无法定位本机账单存储配置，备份未生成。"
            case .coordinatorUnavailable:
                return "本机账单存储暂时无法读取，备份未生成。"
            case .corruptedContainer:
                return "备份文件格式无效或已损坏，未能使用。"
            case .schemaUnsupported(let version):
                return "备份格式版本 \(version) 比当前 App 更新，无法使用。"
            case .checksumMismatch(let name):
                return "备份中的「\(name)」校验不一致，已放弃恢复。"
            case .manifestMissing:
                return "备份缺少清单文件，未能使用。"
            case .packageTooLarge(let bytes):
                return "备份包超出 \(bytes / (1024 * 1024)) MB 上限，未上传。"
            case .restoreFailed(let reason):
                return "恢复未完成：\(reason) 原有数据已保留。"
            }
        }
    }

    /// Preference keys restored on a fresh install. Everything else re-derives itself.
    static let defaultKeys: [String] = [
        "dailyMonthlyBudgetCents",
        "dailyExcludedCategories",
        "incomeDailyBudgetSwitchDay",
        "dailySavingsStartDay",
        "incomeBudgetSourceStartDay",
        "dailyBudgetIncludesAIExpenses",
        "qianji.categoryCatalog.cache.v1",
        "currency",
        "colourScheme",
        "showCents",
        "firstWeekday",
        "firstDayOfMonth",
        "numberEntryType",
    ]

    // MARK: - Packing

    static func build(
        container: NSPersistentContainer,
        defaults: UserDefaults = .standard,
        appSupport: URL? = nil,
        appVersion: String,
        build: String,
        now: Date = Date(),
        calendar: Calendar = DeviceBackup.beijingCalendar
    ) throws -> PackedBackup {
        let support = appSupport ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceBackup-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let snapshot = try sqliteSnapshot(container: container, destination: temporary)
        var files: [(name: String, data: Data)] = [
            ("Main.sqlite", snapshot),
        ]
        for name in ["IncomeSavingsLedger.json", "DailySavingsState.json"] {
            let url = support.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url) {
                files.append((name, data))
            }
        }
        if let defaultsData = try? encodedDefaults(defaults) {
            files.append(("UserDefaults.json", defaultsData))
        }

        let counts = entityCounts(container: container)
        let manifest = Manifest(
            schemaVersion: schemaVersion,
            appVersion: appVersion,
            build: build,
            backupDate: Self.dayKey(now, calendar: calendar),
            createdAt: now,
            transactions: counts.transactions,
            sourceRecords: counts.sourceRecords,
            files: files.map { file in
                Manifest.FileChecksum(name: file.name, bytes: file.data.count, sha256: sha256Hex(file.data))
            }
        )
        let manifestData = try JSONEncoder().encode(manifest)

        var containerData = Data()
        containerData.append(containerMagic)
        containerData.append(UInt32(files.count + 1).encoded)
        containerData.append(tlv(name: manifestFileName, data: manifestData))
        for file in files {
            containerData.append(tlv(name: file.name, data: file.data))
        }
        let compressed = try (containerData as NSData).compressed(using: .zlib) as Data
        if compressed.count > maxPackageBytes {
            throw BackupError.packageTooLarge(compressed.count)
        }
        return PackedBackup(data: compressed, manifest: manifest)
    }

    /// Verifies every checksum and returns the manifest plus the named file payloads.
    static func unpack(_ data: Data) throws -> (manifest: Manifest, files: [String: Data]) {
        guard let inflated = try? (data as NSData).decompressed(using: .zlib) as Data else {
            throw BackupError.corruptedContainer
        }
        guard inflated.starts(with: containerMagic) else { throw BackupError.corruptedContainer }
        var reader = ByteReader(data: inflated, offset: containerMagic.count)
        let count = try reader.readUInt32()
        var entries: [String: Data] = [:]
        for _ in 0..<count {
            let name = try reader.readName()
            let payload = try reader.readPayload()
            entries[name] = payload
        }
        guard reader.isAtEnd else { throw BackupError.corruptedContainer }
        guard let manifestData = entries[manifestFileName] else { throw BackupError.manifestMissing }
        let manifest: Manifest
        do { manifest = try JSONDecoder().decode(Manifest.self, from: manifestData) } catch {
            throw BackupError.manifestMissing
        }
        guard manifest.schemaVersion <= schemaVersion else { throw BackupError.schemaUnsupported(manifest.schemaVersion) }
        for checksum in manifest.files {
            guard let payload = entries[checksum.name] else { throw BackupError.checksumMismatch(checksum.name) }
            guard payload.count == checksum.bytes, sha256Hex(payload) == checksum.sha256 else {
                throw BackupError.checksumMismatch(checksum.name)
            }
        }
        return (manifest, entries)
    }

    // MARK: - Restoring

    /// Reattaches the snapshot and rewrites the auxiliary state. The live store is
    /// removed and re-added with its original description options, so history
    /// tracking and migration flags survive a restore.
    static func apply(
        entries: [String: Data],
        container: NSPersistentContainer,
        defaults: UserDefaults = .standard,
        appSupport: URL? = nil
    ) throws {
        guard let sqlite = entries["Main.sqlite"] else { throw BackupError.checksumMismatch("Main.sqlite") }
        let support = appSupport ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let liveURL = container.persistentStoreDescriptions.first?.url
            ?? support.appendingPathComponent("Main.sqlite")
        guard let description = container.persistentStoreDescriptions.first else {
            throw BackupError.storeDescriptionMissing
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceRestore-\(UUID().uuidString).sqlite")
        do {
            try? FileManager.default.removeItem(at: temporary)
            try sqlite.write(to: temporary)
            let coordinator = container.persistentStoreCoordinator
            if let attached = coordinator.persistentStores.first(where: { $0.url == liveURL }) {
                try coordinator.remove(attached)
            }
            try coordinator.replacePersistentStore(
                at: liveURL, destinationOptions: nil,
                withPersistentStoreFrom: temporary, sourceOptions: nil,
                ofType: NSSQLiteStoreType
            )
            try coordinator.addPersistentStore(
                ofType: NSSQLiteStoreType, configurationName: nil, at: liveURL,
                options: description.options
            )
            container.viewContext.reset()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw BackupError.restoreFailed(String(describing: error))
        }
        try? FileManager.default.removeItem(at: temporary)

        for name in ["IncomeSavingsLedger.json", "DailySavingsState.json"] {
            guard let data = entries[name] else { continue }
            let url = support.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        if let defaultsData = entries["UserDefaults.json"] {
            try? applyDefaults(defaultsData, defaults: defaults)
        }
    }

    // MARK: - TLV container

    private static func tlv(name: String, data: Data) -> Data {
        let nameBytes = Data(name.utf8)
        var chunk = Data()
        chunk.append(UInt32(nameBytes.count).encoded)
        chunk.append(nameBytes)
        chunk.append(UInt64(data.count).encoded)
        chunk.append(data)
        return chunk
    }

    private struct ByteReader {
        let data: Data
        var offset: Int

        var isAtEnd: Bool { offset >= data.count }

        mutating func readBytes(_ count: Int) throws -> Data {
            guard count >= 0, offset + count <= data.count else { throw BackupError.corruptedContainer }
            let slice = data.subdata(in: offset..<offset + count)
            offset += count
            return slice
        }

        mutating func readUInt32() throws -> UInt32 {
            let bytes = try readBytes(4)
            return bytes.enumerated().reduce(0) { result, pair in
                result | (UInt32(pair.element) << (8 * (3 - pair.offset)))
            }
        }

        mutating func readUInt64() throws -> UInt64 {
            let bytes = try readBytes(8)
            return bytes.enumerated().reduce(0) { result, pair in
                result | (UInt64(pair.element) << (8 * (7 - pair.offset)))
            }
        }

        mutating func readName() throws -> String {
            let length = Int(try readUInt32())
            guard length > 0, length <= 256 else { throw BackupError.corruptedContainer }
            let nameBytes = try readBytes(length)
            guard let name = String(data: nameBytes, encoding: .utf8) else { throw BackupError.corruptedContainer }
            return name
        }

        mutating func readPayload() throws -> Data {
            let length = Int(try readUInt64())
            guard length >= 0, length <= Int(Int32.max) else { throw BackupError.corruptedContainer }
            return try readBytes(length)
        }
    }

    // MARK: - Helpers

    private static func sqliteSnapshot(container: NSPersistentContainer, destination: URL) throws -> Data {
        let coordinator = container.persistentStoreCoordinator
        guard let liveURL = container.persistentStoreDescriptions.first?.url else {
            throw BackupError.storeDescriptionMissing
        }
        guard coordinator.persistentStores.contains(where: { $0.url == liveURL }) else {
            throw BackupError.coordinatorUnavailable
        }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try coordinator.replacePersistentStore(
            at: destination, destinationOptions: nil,
            withPersistentStoreFrom: liveURL, sourceOptions: nil,
            ofType: NSSQLiteStoreType
        )
        return try Data(contentsOf: destination)
    }

    private static func entityCounts(container: NSPersistentContainer) -> (transactions: Int, sourceRecords: Int) {
        func count(_ entityName: String) -> Int {
            let request = NSFetchRequest<NSFetchRequestResult>(entityName: entityName)
            let context = container.viewContext
            return (try? context.count(for: request)) ?? 0
        }
        return (count("Transaction"), count("QianjiSourceRecord"))
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: - Preference payloads

    private static func encodedDefaults(_ defaults: UserDefaults) throws -> Data {
        var payload: [String: Any] = [:]
        for key in defaultKeys {
            guard let value = defaults.object(forKey: key) else { continue }
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    payload[key] = ["kind": "bool", "value": number.boolValue] as [String: Any]
                } else {
                    payload[key] = ["kind": "number", "value": number.doubleValue] as [String: Any]
                }
            } else if let string = value as? String {
                payload[key] = ["kind": "string", "value": string] as [String: Any]
            } else if let data = value as? Data {
                payload[key] = ["kind": "data", "value": data.base64EncodedString()] as [String: Any]
            }
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    private static func applyDefaults(_ data: Data, defaults: UserDefaults) throws {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        for (key, entry) in payload where defaultKeys.contains(key) {
            guard let record = entry as? [String: Any], let kind = record["kind"] as? String else { continue }
            switch kind {
            case "bool":
                if let value = record["value"] as? Bool { defaults.set(value, forKey: key) }
            case "number":
                if let value = record["value"] as? Double { defaults.set(value, forKey: key) }
            case "string":
                if let value = record["value"] as? String { defaults.set(value, forKey: key) }
            case "data":
                if let base64 = record["value"] as? String, let value = Data(base64Encoded: base64) {
                    defaults.set(value, forKey: key)
                }
            default:
                continue
            }
        }
    }
}

private extension UInt32 {
    var encoded: Data {
        var value = self
        return withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

private extension UInt64 {
    var encoded: Data {
        var value = self
        return withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
