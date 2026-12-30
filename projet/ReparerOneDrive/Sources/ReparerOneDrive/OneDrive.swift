import AppKit

/// Une bibliothèque synchronisée : le OneDrive du compte ou une bibliothèque SharePoint.
struct Library: Hashable {
    enum Kind: String { case personal = "ODB", shared = "SP" }
    var kind: Kind
    var list: String
    var site: String
    var url: String
    var siteId: String
    var webId: String
    var listId: String
    var localPath: String

    var title: String { kind == .personal ? "OneDrive du compte" : "SharePoint « \(site) - \(list) »" }
    /// Nom court, utilisé pour ranger les éléments mis à l'écart.
    var shortName: String { kind == .personal ? "OneDrive" : (list == "Documents" ? site : list) }

    /// Début du chemin tel qu'il sera en ligne (pour la limite de 400 caractères).
    var onlinePrefix: String {
        let p = replace(url, "^https?://[^/]+/", "")
        if kind == .personal { return p + "/Documents" }
        return p + (list == "Documents" ? "/Shared Documents" : "/" + list)
    }

    /// Lit une ligne « libraryScope = … » de la configuration de OneDrive.
    static func parse(iniLine line: String) -> Library? {
        guard line.hasPrefix("libraryScope = ") else { return nil }
        let quoted = matches("\"([^\"]*)\"", in: line)
        guard quoted.count >= 2, let url = quoted.first(where: { $0.hasPrefix("http") }) else { return nil }
        var rest = line
        if let tenant = quoted.first(where: { $0.range(of: "^[0-9a-f]{8}-[0-9a-f-]{27}$", options: .regularExpression) != nil }),
           let r = line.range(of: "\"\(tenant)\"") {
            rest = String(line[r.upperBound...])
        }
        let ids = matches("\\b([0-9a-f]{32})\\b", in: rest)
        guard ids.count >= 3 else { return nil }
        // "<site>" "<bibliothèque>", ou "MySite" "ODB" pour le OneDrive du compte
        let personal = quoted[1] == "ODB"
        return Library(kind: personal ? .personal : .shared,
                       list: personal ? quoted[0] : quoted[1], site: personal ? quoted[1] : quoted[0],
                       url: url, siteId: ids[0], webId: ids[1], listId: ids[2], localPath: quoted.last ?? "")
    }

    var tsv: String { [kind.rawValue, list, site, url, siteId, webId, listId, localPath].joined(separator: "\t") }

    init(kind: Kind, list: String, site: String, url: String, siteId: String, webId: String, listId: String, localPath: String) {
        (self.kind, self.list, self.site, self.url) = (kind, list, site, url)
        (self.siteId, self.webId, self.listId, self.localPath) = (siteId, webId, listId, localPath)
    }

    init?(tsv: String) {
        let f = tsv.components(separatedBy: "\t")
        guard f.count >= 7, let k = Kind(rawValue: f[0]) else { return nil }
        self.init(kind: k, list: f[1], site: f[2], url: f[3], siteId: f[4], webId: f[5], listId: f[6],
                  localPath: f.count > 7 ? f[7] : "\(f[2]) - \(f[1])")
    }

    /// Lien « Synchroniser » de SharePoint, pour remettre la bibliothèque en place sans passer par le site.
    func syncURL(email: String) -> URL? {
        func guid(_ h: String) -> String {
            let c = Array(h)
            guard c.count == 32 else { return h }
            return "{\(String(c[0..<8]))-\(String(c[8..<12]))-\(String(c[12..<16]))-\(String(c[16..<20]))-\(String(c[20..<32]))}"
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        let q = [("siteId", guid(siteId)), ("webId", guid(webId)), ("listId", guid(listId)),
                 ("userEmail", email), ("webUrl", url), ("webTitle", site), ("listTitle", list)]
        return URL(string: "odopen://sync/?" + q.map { "\($0.0)=\(enc($0.1))" }.joined(separator: "&"))
    }
}

enum OneDrive {
    static let bundleId = "com.microsoft.OneDrive"

    static var version: String {
        (NSDictionary(contentsOfFile: Paths.app + "/Contents/Info.plist")?["CFBundleShortVersionString"] as? String) ?? "?"
    }

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }

    static func email() -> String? {
        let account = NSDictionary(contentsOfFile: Paths.plist)?["AccountInfo_Business1"] as? [String: Any]
        return account?["UserEmail"] as? String
    }

    static var pids: [Int32] { NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).map(\.processIdentifier) }

    static func launch() {
        let started = Date()
        Diag.info("onedrive", "lancement demandé (processus avant : \(pids))")
        run("/usr/bin/open", ["-a", Paths.app])
        for _ in 0..<30 where !isRunning { usleep(500_000) }
        let up = Date().timeIntervalSince(started)
        sleep(15)   // laisse OneDrive se connecter et monter ses emplacements
        if isRunning {
            Diag.info("onedrive", "lancé : processus \(pids), démarré en \(String(format: "%.1f", up)) s, version \(version)")
        } else {
            Diag.error("onedrive", "ne s'est pas lancé après \(Int(Date().timeIntervalSince(started))) s")
        }
    }

    static func quit() {
        let started = Date()
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        Diag.info("onedrive", "fermeture demandée (processus : \(apps.map(\.processIdentifier)))")
        apps.forEach { $0.terminate() }
        for _ in 0..<16 where isRunning { usleep(500_000) }
        let stubborn = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        if !stubborn.isEmpty {
            Diag.warn("onedrive", "ne répond pas à la fermeture normale, fermeture forcée de \(stubborn.map(\.processIdentifier))")
            stubborn.forEach { $0.forceTerminate() }
        }
        sleep(2)
        Diag.info("onedrive", isRunning ? "toujours ouvert après fermeture : \(pids)"
                                       : "fermé en \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    }

    static func restart() {
        Diag.info("onedrive", "redémarrage")
        quit()
        launch()
    }

    /// Bibliothèques synchronisées, d'après la configuration de OneDrive.
    static func syncedLibraries(log: Bool = false) -> [Library] {
        let libs = children(Paths.settings).filter { $0.hasSuffix(".ini") }.flatMap { file -> [Library] in
            let text = (try? String(contentsOfFile: Paths.settings + "/" + file, encoding: .utf8)) ?? ""
            let scopes = text.components(separatedBy: .newlines).filter { $0.hasPrefix("libraryScope") }
            let parsed = scopes.compactMap { Library.parse(iniLine: $0) }
            if log && parsed.count != scopes.count {
                Diag.warn("config", "\(file) : \(scopes.count - parsed.count) ligne(s) libraryScope illisible(s)")
            }
            return parsed
        }
        if log {
            Diag.detail("config", "\(libs.count) bibliothèque(s) dans \(display(Paths.settings))")
            for l in libs {
                Diag.detail("config", "  \(l.kind.rawValue) « \(l.site) » / « \(l.list) » url=\(l.url) siteId=\(l.siteId) webId=\(l.webId) listId=\(l.listId) local=\(l.localPath)")
            }
        }
        return libs
    }

    static func savedLibraries() -> [Library] {
        let text = (try? String(contentsOfFile: Paths.savedLibraries, encoding: .utf8)) ?? ""
        return text.components(separatedBy: .newlines).compactMap { Library(tsv: $0) }.filter { $0.kind == .shared }
    }

    @discardableResult
    static func saveLibraries(_ libs: [Library], email: String) -> Bool {
        let lines = ["email\t\(email)"] + libs.filter { $0.kind == .shared }.map(\.tsv)
        do { try (lines.joined(separator: "\n") + "\n").write(toFile: Paths.savedLibraries, atomically: true, encoding: .utf8); return true }
        catch { Diag.error("config", "liste des bibliothèques non enregistrée : \(Diag.describe(error))"); return false }
    }

    /// Dossier local d'une bibliothèque, et l'emplacement du Finder qui le contient.
    /// Ancien moteur (jusqu'à 26.173) : OneDrive-Bibliothèquespartagées-<org>/<Site - Bibliothèque>
    /// Nouveau moteur (26.189 et après) : un emplacement par bibliothèque, atteint par un lien ~/<org>/<Site - Bibliothèque>
    static func localFolder(_ lib: Library, cloud: String = Paths.cloud) -> (dir: String, root: String)? {
        let base = (lib.localPath as NSString).lastPathComponent
        // Sûr : un emplacement vivant au nom de la bibliothèque, quelle que soit l'écriture (tiret long, espaces, accents).
        // Le nouveau moteur note dans sa configuration une adresse interne, inutilisable telle quelle.
        if lib.kind == .shared {
            let cles = Set([Recherche.cle("\(lib.site) - \(lib.list)"), Recherche.cle(base)]).subtracting([""])
            let memes = Recherche.emplacements(cloud: cloud).filter { cles.contains(Recherche.cle($0.nom)) }
            if let l = Emplacement.plusRecent(memes) ?? memes.first,
               let r = Emplacement.racine(l.chemin) { return (l.chemin, r) }
        }
        var detache: (dir: String, root: String)?   // trouvé, mais plus rattaché : le bilan le dira
        for e in children(cloud) where e.hasPrefix("OneDrive-") && !Emplacement.nomArchive(e) {
            let d = cloud + "/" + e
            guard isDirectory(d) else { continue }
            var trouve: (dir: String, root: String)?
            if lib.kind == .personal {
                if !e.contains("–") && !Raccourcis.estPartageAncien(e) { trouve = (d, d) }
            } else if !base.isEmpty, avecDelai(15, { exists(d + "/" + base) }) == true {
                trouve = (d + "/" + base, d)
            }
            guard let t = trouve else { continue }
            if Emplacement.vivant(d) == true { return t }
            detache = detache ?? t
        }
        if lib.kind == .shared {
            let p = replace(lib.localPath, "^~", Paths.home)
            if isSymlink(p), Emplacement.mene(p) {
                let reel = Emplacement.deplier(p)
                if let r = Emplacement.racine(reel) { return (reel, r) }
            }
        }
        return detache
    }

    static func isAttached(_ root: String) -> Bool {
        let v = Emplacement.vivant(root)
        Diag.detail("contrôle", "rattachement de \(display(root)) : \(v.map { $0 ? "oui" : "NON" } ?? "pas de réponse")")
        return v == true
    }

    /// Liens laissés par d'anciennes synchronisations et qui ne mènent plus nulle part :
    /// ils empêchent OneDrive de recréer le dossier d'une bibliothèque.
    static func orphanLinks() -> [String] {
        var out: [String] = []
        func check(_ p: String) { if isSymlink(p) && !exists(p) { out.append(p) } }
        for n in children(Paths.groupContainer) where n.hasSuffix(".noindex") {
            let nd = Paths.groupContainer + "/" + n
            for c in children(nd).map({ nd + "/" + $0 }) {
                check(c)
                if isDirectory(c) && !isOnlineOnly(c) { children(c).forEach { check(c + "/" + $0) } }
            }
        }
        return out
    }

    /// Valeurs du dernier rapport de diagnostic de OneDrive.
    static func diagnostics() -> [String: String] {
        let text = (try? String(contentsOfFile: Paths.logs + "/SyncDiagnostics.log", encoding: .utf8)) ?? ""
        var d: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: " = ")
            if parts.count == 2 { d[parts[0]] = parts[1] }
        }
        return d
    }

}

/// État en temps réel d'après macOS : opérations en attente et en erreur par emplacement.
enum FileProviderState {
    static func dump() -> String {
        run("/usr/bin/fileproviderctl", ["dump", "-l", "com.microsoft.OneDrive.FileProvider"], timeout: 60).out
    }

    /// macOS masque les noms dans son rapport : première lettre, nombre de lettres au milieu, dernière lettre
    /// (« Maison de l exemple » → « M{17}e »). On calcule la même forme pour s'y retrouver.
    static func obfuscated(_ root: String) -> String? {
        guard let v = xattr(root, "com.apple.file-provider-domain-id") else { return nil }
        return obfuscate(v.components(separatedBy: "/").dropFirst().joined(separator: "/"))
    }

    static func obfuscate(_ name: String) -> String? {
        let c = Array(name.precomposedStringWithCanonicalMapping)
        guard c.count > 2 else { return nil }
        return "\(c.first!){\(c.count - 2)}\(c.last!)"
    }

    static func state(of obfuscatedId: String, in dump: String) -> (jobs: Int, errors: Int)? {
        guard let j = jobs(of: obfuscatedId, in: dump) else { return nil }
        return (j.count, j.filter(\.error).count)
    }

    /// Opérations en attente d'un emplacement : type (« create-item », « fetch-contents »…) et erreur éventuelle.
    static func jobs(of obfuscatedId: String, in dump: String) -> [(type: String, error: Bool)]? {
        let sections = dump.components(separatedBy: "\ndomain: ").filter { $0.hasPrefix(obfuscatedId + " (") }
        // deux emplacements au même nom masqué : on ne sait pas lequel est lequel, donc état inconnu
        if sections.count == 1 {
            return sections[0].components(separatedBy: "\n").compactMap { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("i:"), !t.hasPrefix("i:.trash") else { return nil }
                let words = t.components(separatedBy: " ")
                let type = words.count > 1 ? words[1].trimmingCharacters(in: CharacterSet(charactersIn: ":")) : "?"
                return (type, t.contains("error:"))
            }
        }
        return nil
    }

    /// Les téléchargements viennent du cloud ; tout le reste part du Mac (création, modification, déplacement…).
    static func isDownload(_ type: String) -> Bool { type.contains("fetch") || type.contains("download") }
}
