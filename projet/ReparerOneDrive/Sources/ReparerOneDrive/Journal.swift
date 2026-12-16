import Foundation

/// Trace écrite de chaque renommage et de chaque mise à l'écart, pour pouvoir revenir en arrière.
/// Chaque action est notée AVANT d'être faite (« en cours »), puis confirmée (« fait ») ou non (« échec »).
struct JournalEntry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var action: String       // « renommage » ou « mise à l'écart »
    var library: String
    var from: String         // ancien chemin complet
    var to: String           // nouveau chemin complet
    var status: String       // « en cours », « fait », « échec », « annulé »
}

final class Journal {
    let jsonURL: URL
    let textURL: URL

    init(dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        jsonURL = URL(fileURLWithPath: dir + "/journal.jsonl")
        textURL = URL(fileURLWithPath: dir + "/journal.txt")
    }

    func write(_ e: JournalEntry) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let json = try? enc.encode(e) else { return }
        append(json + Data("\n".utf8), to: jsonURL)
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm:ss"
        let line = "\(f.string(from: e.date))  \(e.action.uppercased()) (\(e.status))  [\(e.library)]\n"
            + "    ancien : \(display(e.from))\n    nouveau : \(display(e.to))\n"
        append(Data(line.utf8), to: textURL)
    }

    /// Note de suivi (synchronisation forcée, activité d'un dossier…) : seulement dans le journal lisible.
    func note(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm:ss"
        append(Data("\(f.string(from: Date()))  \(text)\n".utf8), to: textURL)
    }

    private static let verrou = NSLock()   // le suivi écrit depuis plusieurs fils

    private func append(_ data: Data, to url: URL) {
        Self.verrou.lock(); defer { Self.verrou.unlock() }
        if !exists(url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: url) else {
            Diag.error("journal", "écriture impossible dans \(url.path)")
            return
        }
        h.seekToEndOfFile()
        h.write(data)
        h.synchronizeFile()
        h.closeFile()
    }

    /// Dernier état connu de chaque action, la plus récente en premier.
    func entries() -> [JournalEntry] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let text = (try? String(contentsOf: jsonURL, encoding: .utf8)) ?? ""
        var last: [UUID: JournalEntry] = [:]
        var order: [UUID] = []
        for line in text.components(separatedBy: "\n") where !line.isEmpty {
            guard let e = try? dec.decode(JournalEntry.self, from: Data(line.utf8)) else { continue }
            if last[e.id] == nil { order.append(e.id) }
            last[e.id] = e
        }
        return order.reversed().compactMap { last[$0] }
    }

    /// Actions qu'on peut annuler : faites, et le fichier est toujours à son nouvel emplacement.
    func undoable() -> [JournalEntry] {
        entries().filter { ($0.status == "fait" || $0.status == "en cours") && Actions.annulable($0) }
    }
}

enum Actions {
    /// Chemin libre : ajoute « (2) », « (3) »… si un élément porte déjà ce nom.
    static func unique(_ path: String) -> String {
        guard exists(path) else { return path }
        let ns = path as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? path : ns.deletingPathExtension
        var k = 2
        while true {
            let p = stem + " (\(k))" + (ext.isEmpty ? "" : "." + ext)
            if !exists(p) { return p }
            k += 1
        }
    }

    /// Les plus profonds d'abord : renommer un dossier ne doit pas changer le chemin d'un élément pas encore traité.
    static func deepestFirst(_ items: [NameIssue]) -> [NameIssue] {
        items.sorted { $0.relative.filter { $0 == "/" }.count > $1.relative.filter { $0 == "/" }.count }
    }

    static func move(_ from: String, _ to: String, action: String, library: String, journal: Journal) -> Bool {
        var e = JournalEntry(action: action, library: library, from: from, to: to, status: "en cours")
        journal.write(e)
        do {
            try FileManager.default.createDirectory(atPath: (to as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(atPath: from, toPath: to)
            e.status = "fait"
            journal.write(e)
            Diag.info("fichiers", "\(action) [\(library)] \(from) → \(to) (action \(e.id))")
            return true
        } catch {
            e.status = "échec"
            journal.write(e)
            Diag.error("fichiers", "\(action) [\(library)] \(from) → \(to) : \(Diag.describe(error)) (action \(e.id))")
            return false
        }
    }

    static func rename(_ items: [NameIssue], journal: Journal) -> [String] {
        deepestFirst(items).map { item in
            guard exists(item.path) else { return "Introuvable (déjà traité ?) : \(item.display)" }
            guard item.proposalIsValid else { return "Nom refusé, non renommé : \(item.display)" }
            let newName = item.proposal.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: ":")
            let dest = unique((item.path as NSString).deletingLastPathComponent + "/" + newName)
            return move(item.path, dest, action: "renommage", library: item.library, journal: journal)
                ? "Renommé : \(item.display) → \(display((dest as NSString).lastPathComponent))"
                : "Échec du renommage : \(item.display)"
        }
    }

    static func setAside(_ items: [NameIssue], to root: String, journal: Journal) -> [String] {
        deepestFirst(items).map { item in
            // un élément refusé seulement pour sa longueur peut exister en ligne : le sortir le supprimerait pour tous
            if item.lengthOnly { return "Laissé en place (chemin trop long seulement, à renommer) : \(item.display)" }
            guard exists(item.path) else { return "Introuvable (déjà traité ?) : \(item.display)" }
            let dest = unique(root + "/" + item.library + "/" + item.relative)
            return move(item.path, dest, action: "mise à l'écart", library: item.library, journal: journal)
                ? "Mis à l'écart : \(item.display)"
                : "Échec de la mise à l'écart : \(item.display)"
        }
    }

    /// L'élément est toujours là où on l'a mis, et sa place d'origine est libre. Pour un raccourci
    /// refait, la place d'origine est occupée par le lien que l'app a créé : il sera retiré.
    /// (Un ancien raccourci est souvent un lien mort : « existe » ne suffit pas pour le voir.)
    static func annulable(_ e: JournalEntry) -> Bool {
        let lienRefait = e.action == "raccourci" && isSymlink(e.from)
        return (exists(e.to) || isSymlink(e.to)) && (lienRefait || !(exists(e.from) || isSymlink(e.from)))
    }

    static func undo(_ entries: [JournalEntry], journal: Journal) -> [String] {
        entries.map { e in
            guard annulable(e) else { return "Impossible d'annuler (déplacé ou remplacé depuis) : \(display(e.from))" }
            do {
                if e.action == "raccourci" && isSymlink(e.from) { try FileManager.default.removeItem(atPath: e.from) }
                try FileManager.default.createDirectory(atPath: (e.from as NSString).deletingLastPathComponent,
                                                        withIntermediateDirectories: true)
                try FileManager.default.moveItem(atPath: e.to, toPath: e.from)
                var u = e
                u.status = "annulé"
                u.date = Date()
                journal.write(u)
                Diag.info("fichiers", "annulation \(e.action) : \(e.to) → \(e.from)")
                return "Annulé : \(display(e.from)) est revenu à sa place"
            } catch {
                Diag.error("fichiers", "annulation impossible \(e.to) → \(e.from) : \(Diag.describe(error))")
                return "Échec de l'annulation : \(display(e.from))"
            }
        }
    }

    /// Le dossier de mise à l'écart ne doit être dans aucune zone synchronisée (OneDrive, iCloud…),
    /// sinon le fichier reste synchronisé et le problème reste entier.
    static func isOutsideSync(_ path: String) -> Bool {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if resolved.hasPrefix(Paths.cloud) || resolved.contains("/Library/Mobile Documents") {
            Diag.warn("fichiers", "mise à l'écart refusée : \(resolved) est dans OneDrive ou iCloud")
            return false
        }
        var cur = resolved
        while cur.count > 1 {
            if let d = xattr(cur, "com.apple.file-provider-domain-id") {
                Diag.warn("fichiers", "mise à l'écart refusée : \(cur) est synchronisé (\(d))")
                return false
            }
            if isSymlink(cur) {
                Diag.warn("fichiers", "mise à l'écart refusée : \(cur) est un lien")
                return false
            }
            cur = (cur as NSString).deletingLastPathComponent
        }
        return true
    }
}
