import AppKit

enum RowState { case ok, info, working, problem }

struct Row: Identifiable {
    let id = UUID()
    let state: RowState
    let title: String
    let detail: String
}

struct ReportSection: Identifiable {
    let id = UUID()
    let title: String
    var rows: [Row]
}

/// Ce que le bouton « Réparer » peut faire tout seul.
struct Repairs {
    var launch = false
    var orphans: [String] = []
    var resync: [Library] = []
    var restart = false
    var isEmpty: Bool { !launch && orphans.isEmpty && resync.isEmpty && !restart }
}

struct Report {
    var sections: [ReportSection] = []
    var repairs = Repairs()
    var resetAdvised = false   // une panne connue dont le remède est la remise à zéro
    var issues: [NameIssue] = []
    var raccourcis: [Raccourcis.Item] = []
    var email: String?
    var problems: Int { sections.flatMap(\.rows).filter { $0.state == .problem }.count }
}

final class Checker {
    private var report = Report()
    private let progress: (String) -> Void

    init(progress: @escaping (String) -> Void) { self.progress = progress }

    private func add(_ section: String, _ state: RowState, _ title: String, _ detail: String = "") {
        let row = Row(state: state, title: title, detail: detail)
        let label = ["ok": "ok", "info": "info", "working": "en cours", "problem": "PROBLÈME"]["\(state)"] ?? "?"
        Diag.log(state == .problem ? "ATTENTION" : "INFO", "bilan", "[\(section)] \(label) : \(title)" + (detail.isEmpty ? "" : " — \(detail)"))
        if let i = report.sections.firstIndex(where: { $0.title == section }) {
            report.sections[i].rows.append(row)
        } else {
            report.sections.append(ReportSection(title: section, rows: [row]))
        }
    }

    func run() -> Report {
        Emplacement.oublierMuets()
        let started = Date()
        Diag.info("contrôle", "vérification démarrée")
        defer { Diag.info("contrôle", "vérification terminée en \(String(format: "%.1f", Date().timeIntervalSince(started))) s : \(report.problems) problème(s), \(report.issues.count) nom(s) refusé(s), réparations : \(report.repairs)") }
        progress("OneDrive…")
        let s = "OneDrive"
        guard exists(Paths.app) else {
            add(s, .problem, "OneDrive n'est pas installé dans Applications")
            return report
        }
        add(s, .ok, "Version \(OneDrive.version)",
            (Installation.nouveauMoteur(OneDrive.version) ? "Nouveau moteur de synchronisation" : "Ancien moteur de synchronisation")
            + " · " + Installation.rangement() + " · mises à jour " + (Installation.majBloquees() ? "bloquées" : "actives"))
        if OneDrive.isRunning {
            add(s, .ok, "OneDrive est lancé")
        } else {
            add(s, .problem, "OneDrive n'est pas lancé", "La réparation le lance.")
            report.repairs.launch = true
        }
        guard let email = OneDrive.email() else {
            add(s, .problem, "Aucun compte pro connecté", "Ouvrez OneDrive, connectez-vous, puis vérifiez à nouveau.")
            return report
        }
        report.email = email
        add(s, .ok, "Connecté", email)
        let orphans = OneDrive.orphanLinks()
        if orphans.isEmpty && !RemiseAZero.illisibles().isEmpty {
            add(s, .info, "Restes d'anciennes synchronisations : pas contrôlé", "macOS refuse la lecture d'un dossier de OneDrive. Donnez l'accès complet au disque à Réparer OneDrive (Réglages › Confidentialité).")
        } else if orphans.isEmpty {
            add(s, .ok, "Aucun reste d'ancienne synchronisation")
        } else {
            orphans.forEach { Diag.warn("contrôle", "lien orphelin : \(display($0)) → \((try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) ?? "?")") }
            add(s, .problem, "\(orphans.count) reste(s) d'anciennes synchronisations",
                "Ils empêchent de resynchroniser une bibliothèque. La réparation les supprime.")
            report.repairs.orphans = orphans
        }

        // Bibliothèques
        let current = OneDrive.syncedLibraries(log: true)
        var libraryProblems = 0
        var roots: [String] = []
        var scans: [(dir: String, lib: Library)] = []
        var nonControlees: [String] = []

        func check(_ lib: Library) {
            let sec = lib.title
            progress("\(sec)…")
            func fail(_ t: String, _ d: String = "") { add(sec, .problem, t, d); libraryProblems += 1 }
            switch httpStatus(lib.url) {
            case nil: return fail("Site injoignable", "Vérifiez la connexion Internet.")
            case 404, 410: return fail("Le site n'existe plus en ligne", "Renommé ou supprimé côté SharePoint ? \(lib.url)")
            case let c? where c >= 500: add(sec, .info, "Le site répond par une erreur (\(c))", "Panne passagère côté Microsoft ? Vérifiez à nouveau plus tard.")
            default: add(sec, .ok, "En ligne : le site répond")
            }
            guard current.contains(where: { $0.listId == lib.listId }) else {
                report.repairs.resync.append(lib)
                return fail("N'est plus synchronisé sur ce Mac", "La réparation le resynchronise.")
            }
            add(sec, .ok, "Synchronisation déclarée dans OneDrive")
            guard let found = OneDrive.localFolder(lib) else {
                report.repairs.restart = true
                return fail("Dossier local introuvable", "La réparation redémarre OneDrive.")
            }
            let (dir, root) = found
            Diag.detail("contrôle", "\(lib.title) : dossier local \(display(dir)), emplacement \(display(root))")
            guard OneDrive.isAttached(root) else {
                report.repairs.restart = true
                return fail("L'emplacement n'est plus rattaché à OneDrive", (root as NSString).lastPathComponent)
            }
            guard ReparerOneDrive.run("/bin/ls", [dir], timeout: 30).status == 0 else {
                report.repairs.restart = true
                return fail("Le dossier local ne répond pas", "La réparation redémarre OneDrive.")
            }
            add(sec, .ok, "Dossier local accessible", (dir as NSString).lastPathComponent)
            roots.append(root)
            scans.append((dir, lib))
        }

        if let personal = current.first(where: { $0.kind == .personal }) {
            check(personal)
        } else {
            add("OneDrive du compte", .problem, "N'est pas synchronisé",
                "Dans les réglages de OneDrive, déconnectez puis reconnectez le compte.")
            libraryProblems += 1
        }
        var shared = current.filter { $0.kind == .shared }
        for saved in OneDrive.savedLibraries() where !shared.contains(where: { $0.listId == saved.listId }) {
            shared.append(saved)
        }
        // Aucun nombre imposé : on attend celles vues au dernier bilan sain
        // (une disparue est signalée et resynchronisée par check). Zéro, c'est permis.
        shared.forEach { l in
            let avant = scans.count
            check(l)
            if scans.count == avant { nonControlees.append(l.title) }
        }
        if shared.isEmpty {
            add("SharePoint", .info, "Aucune bibliothèque SharePoint synchronisée",
                "Normal si ce compte n'en utilise pas. Sinon, synchronisez-la depuis SharePoint (bouton « Synchroniser »).")
        }

        // Tout est-il vraiment synchronisé ?
        progress("Synchronisation en temps réel…")
        let rt = "Synchronisation en temps réel"
        let dump = FileProviderState.dump()
        for root in Array(Set(roots)).sorted() {
            let base = (root as NSString).lastPathComponent
            let name = base.contains("Biblioth") || base.contains("SharedLibraries") ? "Bibliothèques partagées"
                : base.contains("–") ? String(base.dropFirst("OneDrive-".count)) : "OneDrive (espace personnel)"
            let o = FileProviderState.obfuscated(root)
            let jobs = o.flatMap { FileProviderState.jobs(of: $0, in: dump) }
            let byType = Dictionary(grouping: jobs ?? [], by: \.type).mapValues(\.count)
            Diag.detail("temps réel", "\(name) : id masqué \(o ?? "?"), rapport macOS \(dump.count) octets, opérations \(jobs.map { "\($0.count)" } ?? "section introuvable") par type \(byType), erreurs \(jobs?.filter(\.error).count ?? 0)")
            if let jobs { for j in jobs where j.error { Diag.warn("temps réel", "\(name) : opération en erreur de type \(j.type)") } }
            guard let o, let st = FileProviderState.state(of: o, in: dump) else {
                add(rt, .info, name, "État non disponible")
                continue
            }
            if st.errors > 0 {
                add(rt, .problem, name, "\(st.errors) élément(s) bloqué(s) en erreur de synchronisation")
                report.repairs.restart = true
            } else if st.jobs > 0 {
                add(rt, .working, name, "\(st.jobs) opération(s) en cours (envoi ou téléchargement). Patientez puis vérifiez à nouveau.")
            } else {
                add(rt, .ok, name, "Tout est synchronisé")
            }
        }

        for t in nonControlees { add(rt, .problem, t, "PAS contrôlée : voir sa ligne plus haut.") }

        // Noms refusés par OneDrive
        progress("Noms de fichiers et dossiers…")
        let nm = "Noms de fichiers et dossiers"
        var nonLus: [String] = []
        for (dir, lib) in scans {
            let t0 = Date()
            let found = NameRules.scan(root: dir, prefix: lib.onlinePrefix, library: lib.shortName, illisible: { nonLus.append($0) })
            Diag.detail("noms", "\(lib.title) : analyse de \(display(dir)) en \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, préfixe en ligne « \(lib.onlinePrefix) », \(found.count) nom(s) refusé(s)")
            for i in found { Diag.warn("noms", "[\(i.library)] \(i.display) : \(i.reasons.joined(separator: "; ")) → proposé « \(i.proposal) »") }
            report.issues += found
        }
        nonLus.forEach { Diag.warn("noms", "dossier illisible : \(display($0))") }
        if !nonLus.isEmpty { add(nm, .info, "\(nonLus.count) dossier(s) illisible(s) : noms pas contrôlés dedans", "Détail dans le journal.") }
        if scans.isEmpty {
            add(nm, .info, "Noms pas contrôlés", "Aucun dossier OneDrive accessible.")
        } else if report.issues.isEmpty && nonLus.isEmpty {
            add(nm, .ok, "Aucun nom refusé par OneDrive")
        } else if !report.issues.isEmpty {
            add(nm, .problem, "\(report.issues.count) élément(s) au nom refusé par OneDrive",
                "Ils ne se synchronisent pas. Ouvrez « Noms refusés » pour les renommer ou les mettre à l'écart.")
        }

        // Santé générale
        progress("Santé de la synchronisation…")
        let h = "Santé de la synchronisation"
        let d = OneDrive.diagnostics()
        let keys = ["timeUtc", "syncProgressState", "syncStallDetected", "scanStateStallDetected", "FilesToUpload", "FilesToDownload", "ChangesToProcess", "ChangesToSend", "numFileFailedUploads", "numFileFailedDownloads", "numFileInWarning", "drivesConnected", "numDrives", "drivesWaitingForInitialSync", "clientVersion"]
        Diag.detail("santé", "SyncDiagnostics.log : " + keys.map { "\($0)=\(d[$0] ?? "-")" }.joined(separator: " "))
        if d.isEmpty {
            add(h, .info, "État de santé inconnu", "Le fichier de diagnostic de OneDrive est absent ou illisible.")
        } else if d["syncStallDetected"] == "1" || d["scanStateStallDetected"] == "1" {
            add(h, .problem, "OneDrive signale une synchronisation bloquée", "La réparation redémarre OneDrive.")
            report.repairs.restart = true
        } else {
            add(h, .ok, "Pas de blocage signalé")
        }
        let up = Int(d["numFileFailedUploads"] ?? "0") ?? 0
        let down = Int(d["numFileFailedDownloads"] ?? "0") ?? 0
        if up + down > 0 {
            add(h, .problem, "Échecs : \(up) envoi(s), \(down) téléchargement(s)")
        } else if !d.isEmpty {
            add(h, .ok, "Aucun échec d'envoi ou de téléchargement")
        }
        // Mémoire de pannes : signes connus dans les journaux de OneDrive
        let journaux = Pannes.journauxRecents()
        let comptes = Pannes.compter(dans: journaux)
        Diag.detail("santé", "signes connus dans les 3 derniers journaux OneDrive : \(comptes)")
        var panne = false
        for p in Pannes.connues where (comptes[p.signe] ?? 0) >= p.seuil {
            panne = true
            add(h, .problem, p.titre, "\(comptes[p.signe] ?? 0) signe(s) dans les journaux. \(p.explication)")
            report.repairs.restart = true
            if p.remede == .remiseAZero { report.resetAdvised = true }
        }
        if journaux.isEmpty {
            add(h, .info, "Pannes connues : pas contrôlé", "Aucun journal de OneDrive lisible.")
        } else if !panne { add(h, .ok, "Aucune panne connue dans les journaux de OneDrive") }

        // Disque presque plein : OneDrive ne peut plus rien télécharger
        if let libre = Sauvegarde.libre(Paths.home) {
            Diag.detail("santé", "espace libre sur le Mac : \(Sauvegarde.go(libre))")
            if libre < 5_000_000_000 {
                add(h, .problem, "Disque presque plein (\(Sauvegarde.go(libre)) libres)",
                    "OneDrive ne peut plus télécharger. Libérez de la place (Corbeille, Téléchargements), puis vérifiez à nouveau.")
            } else {
                add(h, .ok, "Place libre sur le Mac : \(Sauvegarde.go(libre))")
            }
        }

        // Raccourcis (alias, liens, favoris du Finder) : ils cassent quand OneDrive change son rangement
        let rc = "Raccourcis vers OneDrive"
        report.raccourcis = Raccourcis.inventaire(progress: progress)
        func nombre(_ e: Raccourcis.Etat) -> Int { report.raccourcis.filter { $0.etat == e }.count }
        if nombre(.casse) > 0 {
            add(rc, .problem, "\(nombre(.casse)) raccourci(s) cassé(s)",
                "Alias, liens ou favoris du Finder qui ne mènent plus nulle part. Ouvrez « Raccourcis » pour voir la liste et les refaire.")
        }
        if nombre(.archive) > 0 {
            add(rc, .problem, "\(nombre(.archive)) raccourci(s) vers une archive",
                "Ils ouvrent un ancien dossier qui n'est plus synchronisé : ce qu'on y enregistre ne part jamais en ligne. Ouvrez « Raccourcis » pour les corriger.")
        }
        if nombre(.fragile) > 0 {
            add(rc, .info, "\(nombre(.fragile)) raccourci(s) fragile(s)",
                "Ils marchent, mais casseront au prochain changement de rangement de OneDrive. « Raccourcis » peut les consolider.")
        }
        if nombre(.illisible) > 0 {
            add(rc, .info, "\(nombre(.illisible)) élément(s) sans réponse : état inconnu",
                "Accès au Bureau ou à Documents refusé, ou emplacement bloqué.")
        }
        if nombre(.ok) == report.raccourcis.count { add(rc, .ok, "Aucun raccourci cassé ou fragile") }

        // Anciennes archives : du travail y est-il resté ?
        let archives = Archives.toutes()
        let muettes = children(Paths.cloud).filter { $0.hasPrefix("OneDrive") && Emplacement.vivant(Paths.cloud + "/" + $0) == nil }
        if !muettes.isEmpty { add("Anciennes archives de OneDrive", .info, "\(muettes.count) dossier(s) sans réponse : pas contrôlé(s)", muettes.joined(separator: ", ")) }
        if !archives.isEmpty {
            let ar = "Anciennes archives de OneDrive"
            if d.isEmpty {
                add(ar, .info, "Pas comparées", "L'état de OneDrive est inconnu : impossible de savoir s'il a fini de charger. Ne supprimez pas ces archives.")
            } else if ["BytesToDownload", "ChangesToProcess"].contains(where: { (Int(d[$0] ?? "0") ?? 0) > 0 }) {
                add(ar, .working, "Comparaison remise à plus tard", "OneDrive charge encore ses dossiers. Vérifiez à nouveau ensuite.")
            } else {
                progress("Comparaison des anciennes archives avec OneDrive (2 minutes au plus)…")
                let r = Archives.comparer(archives, recherche: Recherche(portes: Raccourcis.portes(), emplacements: Recherche.emplacements()))
                if !r.ecarts.isEmpty {
                    let f = DateFormatter()
                    f.dateFormat = "dd/MM/yyyy HH:mm"
                    let liste = Paths.support + "/fichiers-restes-dans-les-archives.txt"
                    let lignes = r.ecarts.map { "\(f.string(from: $0.date))\t\($0.quoi)\t\(display($0.chemin))" }
                    let ecrite = (try? (lignes.joined(separator: "\n") + "\n").write(toFile: liste, atomically: true, encoding: .utf8)) != nil
                    let exemples = r.ecarts.prefix(3).map { "« \(($0.chemin as NSString).lastPathComponent) » (\(f.string(from: $0.date)))" }.joined(separator: ", ")
                    add(ar, .problem, "\(r.ecarts.count) fichier(s) à récupérer peut-être",
                        "Absents de OneDrive au même endroit, ou différents dans l'archive. Les derniers : \(exemples). "
                        + (ecrite ? "Liste : \(display(liste)). " : "") + "Ne supprimez pas l'archive avant d'avoir regardé.")
                }
                for n in r.sansVraiDossier {
                    add(ar, .info, "« \(n) » : pas comparée", "Aucun dossier synchronisé ne lui correspond sur ce Mac. Ne supprimez pas l'archive.")
                }
                if !r.complet { add(ar, .info, "Comparaison incomplète", "Trop longue, ou un dossier n'a pas répondu : il peut manquer des fichiers à la liste.") }
                if r.ecarts.isEmpty && r.complet && r.sansVraiDossier.isEmpty {
                    add(ar, .ok, "Rien à récupérer : les \(r.total) fichier(s) des archives sont dans OneDrive")
                }
            }
        }

        // Après une remise à zéro : les fichiers de la sauvegarde sont-ils tous revenus ?
        if let sauvegarde = UserDefaults.standard.string(forKey: Sauvegarde.cleDerniere), exists(sauvegarde) {
            let sv = "Sauvegarde d'avant la remise à zéro"
            let enCours = ["BytesToDownload", "ChangesToProcess"].contains { (Int(d[$0] ?? "0") ?? 0) > 0 }
            if d.isEmpty {
                add(sv, .info, "Pas comparée", "L'état de OneDrive est inconnu : impossible de savoir s'il a fini de charger. Gardez la sauvegarde.")
            } else if libraryProblems > 0 || enCours {
                // OneDrive recharge ses dossiers par vagues : conclure « absent » trop tôt serait faux
                add(sv, .working, "Comparaison remise à plus tard",
                    "OneDrive charge encore ses dossiers (5 à 10 minutes après la reconnexion). Vérifiez à nouveau ensuite.")
            } else {
                progress("Comparaison avec la sauvegarde…")
                let r = Sauvegarde.absents(de: sauvegarde, portes: Raccourcis.portes())
                if r.total == 0 {
                    add(sv, .info, "Sauvegarde vide ou illisible : pas comparée", display(sauvegarde))
                } else if r.absents.isEmpty {
                    add(sv, .ok, "Les \(r.total) fichier(s) de la sauvegarde sont dans OneDrive", "Comparés par leur nom. \(display(sauvegarde))")
                } else {
                    let liste = sauvegarde + "/absents-de-onedrive.txt"
                    try? (r.absents.joined(separator: "\n") + "\n").write(toFile: liste, atomically: true, encoding: .utf8)
                    add(sv, .problem, "\(r.absents.count) fichier(s) sur \(r.total) absents de OneDrive",
                        "Ils n'existent peut-être que dans la sauvegarde : remettez-les à la main. Liste : \(display(liste))")
                }
            }
        }

        // Quand les bibliothèques vont bien, on les retient pour pouvoir les remettre en place plus tard.
        if libraryProblems == 0 { OneDrive.saveLibraries(current, email: email) }
        return report
    }

    /// Réparations automatiques. Ne supprime rien d'autre que des liens orphelins.
    static func repair(_ r: Repairs, email: String?, progress: (String) -> Void) {
        Diag.info("réparation", "démarrée : lancer=\(r.launch) orphelins=\(r.orphans.count) resynchro=\(r.resync.map(\.title)) redémarrer=\(r.restart)")
        defer { Diag.info("réparation", "terminée") }
        if r.launch && !OneDrive.isRunning {
            progress("Lancement de OneDrive…")
            OneDrive.launch()
        }
        if !r.orphans.isEmpty {
            progress("Suppression des restes d'anciennes synchronisations…")
            OneDrive.quit()
            r.orphans.forEach { p in
                do { try FileManager.default.removeItem(atPath: p); Diag.info("réparation", "lien orphelin supprimé : \(display(p))") }
                catch { Diag.error("réparation", "suppression impossible de \(display(p)) : \(Diag.describe(error))") }
            }
            OneDrive.launch()
        }
        for lib in r.resync {
            guard let email, let url = lib.syncURL(email: email) else { continue }
            progress("Resynchronisation de \(lib.title)…")
            Diag.info("réparation", "resynchronisation de \(lib.title) via \(url.absoluteString)")
            NSWorkspace.shared.open(url)
            for _ in 0..<36 where !OneDrive.syncedLibraries().contains(where: { $0.listId == lib.listId }) { sleep(5) }
            let back = OneDrive.syncedLibraries().contains { $0.listId == lib.listId }
            back ? Diag.info("réparation", "\(lib.title) de nouveau déclarée dans OneDrive")
                 : Diag.warn("réparation", "\(lib.title) toujours absente de la configuration après 3 min")
        }
        if r.restart {
            progress("Redémarrage de OneDrive…")
            OneDrive.restart()
        }
    }
}
