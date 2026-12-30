import Foundation
import os

/// Journal de diagnostic technique (pour l'administrateur, pas pour l'utilisateur) :
/// ~/Library/Logs/Reparer OneDrive/diagnostic-AAAA-MM-JJ.log, gardé 30 jours,
/// et visible aussi dans l'application Console (sous-système io.github.thomasfaye3.reparer-onedrive).
enum Diag {
    static let dir = Paths.home + "/Library/Logs/Reparer OneDrive"
    private static let queue = DispatchQueue(label: "diagnostic")
    private static let logger = Logger(subsystem: "io.github.thomasfaye3.reparer-onedrive", category: "diagnostic")
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static var currentFile: String { dir + "/diagnostic-\(day.string(from: Date())).log" }

    /// niveau : INFO, DÉTAIL, ATTENTION, ERREUR ; catégorie : app, commande, contrôle, onedrive, fichiers, suivi…
    static func log(_ level: String, _ category: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(level)] [\(category)] \(message)\n"
        switch level {
        case "ERREUR": logger.error("[\(category, privacy: .public)] \(message, privacy: .private)")
        case "ATTENTION": logger.warning("[\(category, privacy: .public)] \(message, privacy: .private)")
        default: logger.info("[\(category, privacy: .public)] \(message, privacy: .private)")
        }
        queue.async {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let path = currentFile
            if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
            guard let h = FileHandle(forWritingAtPath: path) else { return }
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            h.closeFile()
        }
    }

    static func info(_ c: String, _ m: String) { log("INFO", c, m) }
    static func detail(_ c: String, _ m: String) { log("DÉTAIL", c, m) }
    static func warn(_ c: String, _ m: String) { log("ATTENTION", c, m) }
    static func error(_ c: String, _ m: String) { log("ERREUR", c, m) }

    /// Erreur système lisible : message, domaine et code.
    static func describe(_ e: Error) -> String {
        let n = e as NSError
        return "\(n.localizedDescription) (domaine=\(n.domain) code=\(n.code))"
    }

    /// Attend la fin des écritures (avant de quitter, ou dans les tests).
    static func flush() { queue.sync {} }

    /// En-tête de session et ménage des journaux de plus de 30 jours.
    static func startSession() {
        let info = ProcessInfo.processInfo
        let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        info_("─────── nouvelle session ───────")
        info_("Réparer OneDrive \(app), binaire \(arch)\(translated == 1 ? " via Rosetta" : ""), pid \(info.processIdentifier)")
        info_("macOS \(info.operatingSystemVersionString), machine \(Host.current().localizedName ?? "?"), utilisateur \(NSUserName())")
        info_("OneDrive installé : \(exists(Paths.app) ? OneDrive.version : "absent"), lancé : \(OneDrive.isRunning ? "oui" : "non")")
        let limit = Date().addingTimeInterval(-30 * 86400)
        for f in children(dir) where f.hasPrefix("diagnostic-") {
            let p = dir + "/" + f
            if let d = try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date, d < limit {
                try? FileManager.default.removeItem(atPath: p)
            }
        }
    }
    private static func info_(_ m: String) { info("app", m) }
}
