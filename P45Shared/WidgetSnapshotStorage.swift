import Foundation

enum WidgetSharing {
    static let kind = "P45VehicleStatusV2"
    static let defaultGroup = "group.no.openblue.p45"

    /// AltStore/SideStore can remap App Groups when re-signing both bundles.
    /// Read their signed group metadata rather than assuming the original ID.
    static func groupCandidates(info: [String: Any]) -> [String] {
        let configured = info["P45WidgetGroup"] as? String ?? defaultGroup
        let injected = (info["ALTAppGroups"] as? [String]) ?? (info["ALTAppGroups"] as? String).map { [$0] } ?? []
        let namespace = configured.hasPrefix("group.") ? String(configured.dropFirst(6)) : configured
        let matching = injected.filter {
            $0 == configured || $0.hasPrefix(configured + ".") || $0.hasSuffix("." + namespace)
                || $0.contains("." + namespace + ".")
        }
        var unique = [String]()
        for candidate in matching + [configured] where !unique.contains(candidate) { unique.append(candidate) }
        return unique
    }

    static func liveStorage() -> WidgetSnapshotStorage {
        #if canImport(Darwin)
        for group in groupCandidates(info: Bundle.main.infoDictionary ?? [:]) {
            if let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return WidgetSnapshotStorage(directory: directory)
            }
        }
        #endif
        // Do not fall back to standard defaults: they are not shared with the widget.
        return WidgetSnapshotStorage(directory: nil)
    }
}

struct WidgetSnapshotStorage {
    let directory: URL?
    var available: Bool { directory != nil }
    private var file: URL? { directory?.appendingPathComponent("p45-widget-status.json") }

    func save(_ snapshot: WidgetSnapshot) throws {
        guard let file else { return }
        let data = try JSONEncoder().encode(snapshot.sanitized())
        var options: Data.WritingOptions = [.atomic]
        #if canImport(Darwin)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try data.write(to: file, options: options)
    }

    func load() -> WidgetSnapshot? {
        guard let file,
              let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 16_384,
              let data = try? Data(contentsOf: file),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data), snapshot.version == 1 else { return nil }
        return snapshot.sanitized()
    }
}
