import AppKit

/// Sauvegarde avant remise à zéro. On COPIE, jamais on ne déplace : déplacer dans
/// un emplacement OneDrive serait vu comme une suppression et partirait dans le cloud.
/// Les fichiers « en ligne uniquement » ne sont jamais lus (ils seraient téléchargés) :
/// on en garde seulement l'inventaire.
enum Sauvegarde {
    static let marge = 1.2                            // taille + 20 %
    static let reserveMac: Int64 = 10_000_000_000     // laissé libre pour que macOS tourne

    struct Mesure {
        var racines: [String] = []
        var fichiers: [(chemin: String, octets: Int64)] = []   // présents sur le Mac
        var octets: Int64 = 0
        var enLigne: [(chemin: String, octets: Int64)] = []    // dans le cloud seulement
        var illisibles: [String] = []                            // pas pu être lus : la sauvegarde ne serait pas complète
        var ignores = 0                                          // liens et éléments spéciaux
    }

    /// Emplacements OneDrive, sauf les archives datées de macOS (laissées en place). Au moindre doute, on sauvegarde :
    /// une bibliothèque « Compta (2026) » a une parenthèse dans son nom sans être une archive.
    static func racines(cloud: String = Paths.cloud) -> [String] {
        children(cloud).filter { $0.hasPrefix("OneDrive") && !Emplacement.nomArchive($0) }
            .map { cloud + "/" + $0 }.filter(isDirectory)
    }

    static func mesurer(racines: [String] = racines(), progress: (String) -> Void) -> Mesure {
        var m = Mesure(racines: racines)
        func rate(_ p: String) { if (p as NSString).lastPathComponent != ".Trash" { m.illisibles.append(p) } }   // corbeille, protégée par macOS
        for r in m.racines {
            progress("Mesure de « \((r as NSString).lastPathComponent) »…")
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: r), includingPropertiesForKeys: nil,
                                                         options: [], errorHandler: { u, err in
                Diag.warn("sauvegarde", "lecture impossible de \(display(u.path)) : \(Diag.describe(err))"); rate(u.path); return true
            }) else { rate(r); continue }
            for case let u as URL in e {
                var st = stat()
                guard lstat(u.path, &st) == 0 else { rate(u.path); continue }
                let online = st.st_flags & 0x4000_0000 != 0
                switch st.st_mode & S_IFMT {
                case S_IFDIR:
                    // dossier pas encore téléchargé : y entrer le ferait télécharger
                    if online { e.skipDescendants(); m.enLigne.append((u.path, 0)) }
                case S_IFREG:
                    if online { m.enLigne.append((u.path, Int64(st.st_size))) }
                    else { m.fichiers.append((u.path, Int64(st.st_size))); m.octets += Int64(st.st_size) }
                default:
                    m.ignores += 1
                }
            }
        }
        Diag.info("sauvegarde", "mesure : \(m.racines.count) emplacement(s), \(m.fichiers.count) fichier(s) sur le Mac pour \(go(m.octets)), \(m.enLigne.count) élément(s) en ligne uniquement, \(m.ignores) ignoré(s)")
        return m
    }

    static func besoin(_ octets: Int64) -> Int64 { Int64((Double(octets) * marge).rounded(.up)) }
    static func tientSurLeMac(_ octets: Int64, libre: Int64) -> Bool { libre >= besoin(octets) + reserveMac }

    static func libre(_ path: String) -> Int64? {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let i = v?.volumeAvailableCapacityForImportantUsage, i > 0 { return i }
        return v?.volumeAvailableCapacity.map(Int64.init)   // lecteurs réseau : pas de « usage important »
    }

    static func go(_ o: Int64) -> String { ByteCountFormatter.string(fromByteCount: o, countStyle: .file) }

    /// Nouveau dossier de sauvegarde. Sur le Mac : directement dans le dossier personnel,
    /// suffixe .nosync (iCloud l'ignore), jamais dans Documents ni le Bureau.
    static func dossier(dans parent: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return parent + "/OneDrive-Sauvegarde-\(f.string(from: Date()))" + (parent == Paths.home ? ".nosync" : "")
    }

    /// Copie tout, puis vérifie la taille de chaque copie. Renvoie les échecs :
    /// s'il y en a un seul, on ne remet PAS à zéro.
    static func copier(_ m: Mesure, vers dest: String, progress: (String) -> Void) -> [String] {
        let fm = FileManager.default
        let base = Paths.cloud + "/"
        var echecs = m.illisibles.map { "Lecture impossible, donc pas sauvegardé : \(display($0))" }
        do { try fm.createDirectory(atPath: dest, withIntermediateDirectories: true) }
        catch { return ["Création de \(display(dest)) impossible : \(Diag.describe(error))"] }
        Diag.info("sauvegarde", "copie de \(m.fichiers.count) fichier(s) (\(go(m.octets))) vers \(display(dest))")
        for (i, f) in m.fichiers.enumerated() {
            if i % 100 == 0 { progress("Sauvegarde : \(i) / \(m.fichiers.count) fichiers…") }
            guard f.chemin.hasPrefix(base) else { echecs.append("Chemin inattendu : \(display(f.chemin))"); continue }
            let cible = dest + "/" + f.chemin.dropFirst(base.count)
            do {
                try fm.createDirectory(atPath: (cible as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try fm.copyItem(atPath: f.chemin, toPath: cible)
                let taille = (try? fm.attributesOfItem(atPath: cible)[.size] as? Int64) ?? -1
                if taille != f.octets { echecs.append("Copie incomplète : \(display(f.chemin))") }
            } catch {
                echecs.append("\(display(f.chemin)) : \(Diag.describe(error))")
            }
        }
        // l'inventaire de ce qui reste dans le cloud, pour savoir ce qu'on n'a pas copié
        let tsv = m.enLigne.map { "\($0.octets)\t\($0.chemin.hasPrefix(base) ? String($0.chemin.dropFirst(base.count)) : $0.chemin)" }
        do { try (tsv.joined(separator: "\n") + "\n").write(toFile: dest + "/fichiers-en-ligne-uniquement.tsv", atomically: true, encoding: .utf8) }
        catch { echecs.append("Inventaire impossible : \(Diag.describe(error))") }
        echecs.forEach { Diag.error("sauvegarde", $0) }
        Diag.info("sauvegarde", echecs.isEmpty ? "terminée sans échec" : "\(echecs.count) échec(s) : remise à zéro annulée")
        return echecs
    }

    static let cleDerniere = "derniereSauvegarde"   // réglage de l'app : dossier de la dernière sauvegarde
    static let horsCopie: Set<String> = ["fichiers-en-ligne-uniquement.tsv", "absents-de-onedrive.txt"]

    /// Après la reconnexion : chaque fichier de la sauvegarde est-il revenu dans OneDrive ?
    /// On ne regarde que les noms (aucun téléchargement). Le rangement a pu changer entre-temps
    /// (ancienne ↔ nouvelle version) : on retrouve chaque dossier par les portes.
    static func absents(de dossier: String, portes: [Raccourcis.Porte], cloud: String = Paths.cloud) -> (total: Int, absents: [String]) {
        var total = 0, absents: [String] = []
        guard let e = FileManager.default.enumerator(atPath: dossier) else { return (0, []) }
        for case let rel as String in e {
            let nom = (rel as NSString).lastPathComponent
            guard !isDirectory(dossier + "/" + rel), !horsCopie.contains(nom), nom != ".DS_Store" else { continue }
            total += 1
            let direct = cloud + "/" + rel
            let la = [direct, Raccourcis.nouvelleCible(direct, portes: portes)].compactMap { $0 }.contains { c in
                avecDelai(15, { var st = stat(); return lstat(c, &st) == 0 }) == true
            }
            if !la { absents.append(rel) }
        }
        return (total, absents)
    }
}

/// Remise à zéro complète de OneDrive, élément par élément puis vérifiée
/// (l'outil de Microsoft laisse des restes qui bloquent l'ajout des bibliothèques).
/// Ne touche qu'à la configuration de OneDrive : les fichiers sont sauvegardés avant,
/// et les anciennes archives restent en place (elles peuvent contenir du travail jamais envoyé).
enum RemiseAZero {
    static let domaines = ["com.microsoft.OneDrive", "com.microsoft.OneDriveUpdater",
                           "com.microsoft.OneDriveStandaloneUpdater", "UBF8T346G9.OfficeOneDriveSyncIntegration"]

    /// Configuration de OneDrive à effacer, telle qu'elle existe sur ce Mac.
    static func elements() -> [String] {
        let L = Paths.home + "/Library"
        var out = ["Application Support/OneDrive", "Application Support/com.microsoft.OneDrive",
                   "Application Support/com.microsoft.OneDriveStandaloneUpdater",
                   "Application Support/OneDriveStandaloneUpdater",
                   "Logs/OneDrive", "WebKit/com.microsoft.OneDrive",
                   "Preferences/UBF8T346G9.OfficeOneDriveSyncIntegration.plist"].map { L + "/" + $0 }
        func motif(_ dir: String, _ garde: (String) -> Bool) {
            out += children(L + "/" + dir).filter(garde).map { L + "/" + dir + "/" + $0 }
        }
        motif("Caches") { $0.hasPrefix("com.microsoft.OneDrive") }
        motif("HTTPStorages") { $0.hasPrefix("com.microsoft.OneDrive") }
        motif("Preferences") { $0.hasPrefix("com.microsoft.OneDrive") && $0.hasSuffix(".plist") }
        motif("Group Containers/UBF8T346G9.ms") { $0.contains("OneDrive") }
        motif("Caches/com.plausiblelabs.crashreporter.data") { $0.hasPrefix("com.microsoft.OneDrive") }
        // Le contenu seulement : macOS interdit d'effacer ces dossiers eux-mêmes et leur fichier de
        // métadonnées. Les bases du nouveau moteur (.Dbfs…) qui restent ici font dire à une version
        // plus ancienne « Mise à jour de OneDrive obligatoire » (vu sous macOS 27).
        // Dans « Containers », macOS pose des passerelles vers le vrai ~/Library (Mail, Fonts, Keychains…) :
        // elles ne sont pas à OneDrive, on les laisse.
        for d in conteneurs() where !isSymlink(L + "/" + d) {   // un lien à la place du dossier : on n'efface pas ce qu'il vise
            motif(d) { $0 != ".com.apple.containermanagerd.metadata.plist"
                && !(d.hasPrefix("Containers/") && isSymlink(L + "/" + d + "/" + $0)) }
        }
        // garde-fou : jamais rien dans les emplacements synchronisés
        return out.filter { (exists($0) || isSymlink($0)) && !$0.hasPrefix(Paths.cloud) }
    }

    /// Dossiers protégés dont on vide le contenu (chemins depuis ~/Library).
    static func conteneurs() -> [String] {
        ["Group Containers/UBF8T346G9.OneDriveStandaloneSuite", "Group Containers/UBF8T346G9.OfficeOneDriveSyncIntegration"]
            + children(Paths.home + "/Library/Containers").filter { $0.hasPrefix("com.microsoft.OneDrive") }
                .map { "Containers/" + $0 + "/Data/Library" }
    }

    /// Dossiers que macOS refuse de nous laisser lire : impossible alors de dire « propre ».
    static func illisibles() -> [String] {
        conteneurs().map { Paths.home + "/Library/" + $0 }
            .filter { exists($0) && (try? FileManager.default.contentsOfDirectory(atPath: $0)) == nil }
    }

    /// Outils qui relancent OneDrive tout seuls (tâches de l'utilisateur, hors Microsoft) : ils peuvent
    /// le relancer en pleine remise à zéro. Renvoie leur nom de service.
    static func outilsDeRelance() -> [String] {
        let d = Paths.home + "/Library/LaunchAgents"
        return children(d).filter { $0.hasSuffix(".plist") && !$0.hasPrefix("com.microsoft.") }.compactMap { f in
            guard let p = NSDictionary(contentsOfFile: d + "/" + f), let label = p["Label"] as? String,
                  p.description.lowercased().contains("onedrive") else { return nil }
            return label
        }
    }

    /// Entrées du trousseau qui parlent de OneDrive (mots de passe génériques seulement).
    static func entreesTrousseau() -> [(svce: String, acct: String, labl: String)] {
        let out = run("/usr/bin/security", ["dump-keychain"], timeout: 60).out
        var res: [(svce: String, acct: String, labl: String)] = []
        var cur: [String: String] = [:]
        var generique = false
        func flush() {
            let parle = ["svce", "labl", "icmt"].contains { cur[$0]?.lowercased().contains("onedrive") == true }
            if generique && parle { res.append((cur["svce"] ?? "", cur["acct"] ?? "", cur["labl"] ?? "")) }
            cur = [:]; generique = false
        }
        for line in out.components(separatedBy: "\n") {
            if line.hasPrefix("keychain:") { flush(); continue }
            if line.hasPrefix("class:") { generique = line.contains("\"genp\""); continue }
            for k in ["svce", "acct", "labl", "icmt"] {
                guard let r = line.range(of: "\"\(k)\"<blob>=\"") else { continue }
                var v = String(line[r.upperBound...])
                if v.hasSuffix("\"") { v.removeLast() }
                cur[k] = v
            }
        }
        flush()
        return res
    }

    /// Dossiers du dossier personnel qui ne contiennent que des liens morts vers
    /// d'anciens emplacements OneDrive (nouveau moteur : ~/<organisation>/…).
    static func dossiersDeLiensMorts() -> [String] {
        children(Paths.home).map { Paths.home + "/" + $0 }.filter { d in
            guard isDirectory(d) else { return false }
            let c = children(d).filter { $0 != ".DS_Store" }.map { d + "/" + $0 }
            return !c.isEmpty && c.allSatisfy { p in
                isSymlink(p) && !exists(p)
                    && ((try? FileManager.default.destinationOfSymbolicLink(atPath: p))?.contains("/Library/CloudStorage/") == true)
            }
        }
    }

    static func liensMorts() -> [String] {
        children(Paths.home).filter { $0.hasPrefix("OneDrive") }.map { Paths.home + "/" + $0 }
            .filter { isSymlink($0) && !exists($0) }
    }

    /// Anciens emplacements archivés par macOS « (date) », plus rattachés à OneDrive.
    static func archives() -> [String] {
        Archives.toutes()
    }

    @discardableResult
    static func executer(simulation: Bool, relancer: Bool = true, progress: (String) -> Void) -> [String] {
        func etape(_ s: String) { progress(s); Diag.info("remise à zéro", s) }
        func agir(_ quoi: String, _ action: () throws -> Void) -> Bool {
            if simulation { Diag.info("remise à zéro", "SIMULATION, serait fait : \(quoi)"); return true }
            do { try action(); Diag.info("remise à zéro", "fait : \(quoi)"); return true }
            catch { Diag.warn("remise à zéro", "échec : \(quoi) — \(Diag.describe(error))"); return false }
        }
        let fm = FileManager.default
        Diag.info("remise à zéro", simulation ? "SIMULATION : rien ne sera modifié" : "démarrée")

        let outils = outilsDeRelance()
        for o in outils {
            _ = agir("mettre en pause l'outil de relance \(o)") { run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(o)"]) }
        }
        var desinscrits = true
        if !simulation {
            etape("Fermeture de OneDrive…")
            OneDrive.quit()
            run("/usr/bin/pkill", ["-9", "-f", "/Applications/OneDrive.app/Contents"])
            etape("Désinscription des emplacements auprès de macOS…")
            desinscrits = run(Paths.app + "/Contents/MacOS/OneDrive", ["/removedomains"], timeout: 120).status == 0
            sleep(3)
        }

        let cibles = elements()
        etape("Effacement de la configuration de OneDrive (\(cibles.count) élément(s))…")
        let ratees = cibles.filter { c in !agir("effacer \(display(c))") { try fm.removeItem(atPath: c) } }

        etape("Réglages et trousseau…")
        for d in domaines { _ = agir("defaults delete \(d)") { run("/usr/bin/defaults", ["delete", d]) } }
        _ = agir("relire les réglages (cfprefsd)") { run("/usr/bin/killall", ["cfprefsd"]) }
        let entrees = entreesTrousseau()
        Diag.info("remise à zéro", "\(entrees.count) entrée(s) OneDrive dans le trousseau")
        for e in entrees {
            var args = ["delete-generic-password"]
            if !e.svce.isEmpty { args += ["-s", e.svce] } else if !e.labl.isEmpty { args += ["-l", e.labl] } else { continue }
            if !e.acct.isEmpty { args += ["-a", e.acct] }
            _ = agir("trousseau : \(e.svce.isEmpty ? e.labl : e.svce)") { run("/usr/bin/security", args) }
        }

        etape("Anciens emplacements et liens morts…")
        // jamais d'archive supprimée : elle n'est pas dans la sauvegarde, et du travail a pu y rester
        let gardees = archives()
        gardees.forEach { Diag.info("remise à zéro", "archive laissée en place : \(display($0))") }
        for l in liensMorts() { _ = agir("lien mort supprimé : \(display(l))") { try fm.removeItem(atPath: l) } }
        for d in dossiersDeLiensMorts() { _ = agir("Corbeille : \(display(d))") { try fm.trashItem(at: URL(fileURLWithPath: d), resultingItemURL: nil) } }

        var bilan: [String] = []
        if simulation {
            bilan.append("Simulation : \(cibles.count) élément(s) de configuration, \(entrees.count) entrée(s) de trousseau, \(gardees.count) archive(s) laissée(s) en place. Détail dans le journal.")
        } else {
            let restes = elements()
            restes.forEach { Diag.warn("remise à zéro", "toujours présent après effacement : \(display($0))") }
            bilan.append(restes.isEmpty ? "Configuration de OneDrive effacée entièrement."
                                        : "Configuration effacée, sauf \(restes.count) élément(s) que macOS protège (détail dans le journal).")
            if !desinscrits { bilan.append("ATTENTION : macOS n'a pas confirmé le retrait des anciens emplacements OneDrive. S'il en reste dans le Finder, redémarrez le Mac puis recommencez.") }
            let trousseau = entreesTrousseau().count
            if trousseau > 0 { bilan.append("\(trousseau) entrée(s) OneDrive encore dans le trousseau : sans gravité si la connexion marche.") }
            if !ratees.isEmpty { Diag.warn("remise à zéro", "\(ratees.count) effacement(s) refusé(s)") }
            if !gardees.isEmpty { bilan.append("\(gardees.count) ancienne(s) archive(s) laissée(s) en place : « Vérifier » dira s'il y reste des fichiers à récupérer.") }
            let fermes = illisibles()
            fermes.forEach { Diag.warn("remise à zéro", "ILLISIBLE, contenu non contrôlé : \(display($0))") }
            if !fermes.isEmpty {
                bilan.append("ILLISIBLE : macOS refuse la lecture de \(fermes.count) dossier(s) de OneDrive, impossible de confirmer qu'ils sont vides. Donnez l'accès complet au disque à Réparer OneDrive (Réglages › Confidentialité), puis recommencez.")
            }
            let actifs = outils.filter { run("/bin/launchctl", ["print", "gui/\(getuid())/\($0)"]).status == 0 }
            let pauses = outils.filter { !actifs.contains($0) }
            if !pauses.isEmpty { bilan.append("Outil(s) qui relançaient OneDrive mis en pause jusqu'à la prochaine ouverture de session : \(pauses.joined(separator: ", ")).") }
            if !actifs.isEmpty { bilan.append("ATTENTION : outil(s) qui relancent OneDrive toujours actifs : \(actifs.joined(separator: ", ")).") }
            if relancer {
                etape("Relance de OneDrive…")
                OneDrive.launch()
            }
            let n = OneDrive.savedLibraries().count
            bilan.append("Connectez-vous dans OneDrive avec le compte pro, puis cliquez sur « Vérifier » : "
                         + (n > 0 ? "l'app remettra en place vos \(n) bibliothèque(s) SharePoint avec « Réparer »." : "l'app contrôlera que tout est revenu."))
        }
        Diag.info("remise à zéro", "terminée")
        return bilan
    }
}
