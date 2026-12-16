import AppKit
import CoreServices

/// Exécute un travail avec un délai maximum. nil = pas de réponse : un emplacement OneDrive
/// cassé bloque les lectures pendant des minutes, et une lecture sans réponse n'est JAMAIS « OK ».
func avecDelai<T>(_ secondes: TimeInterval, _ travail: @escaping () -> T) -> T? {
    var resultat: T?
    let fini = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { let r = travail(); resultat = r; fini.signal() }
    return fini.wait(timeout: .now() + secondes) == .timedOut ? nil : resultat
}

/// Raccourcis vers OneDrive : alias et liens du Bureau, de Documents et du dossier personnel,
/// favoris de la barre latérale du Finder.
///
/// OneDrive change l'adresse réelle de ses dossiers (~/Library/CloudStorage/…) d'une version à
/// l'autre : « Bibliothèques partagées » jusqu'à la 26.173, un dossier par bibliothèque ensuite.
/// Un alias garde cette adresse réelle, donc il casse. Les liens que OneDrive recrée lui-même
/// dans le dossier personnel (~/OneDrive - <org>, ~/<org>/<Site - Bibliothèque>) gardent le même
/// nom dans les deux rangements : ce sont les « portes ». On refait chaque raccourci en passant
/// par elles. Aucun nom d'organisation n'est écrit ici : tout est lu sur le disque.
enum Raccourcis {
    enum Etat: String { case ok = "OK", archive = "Vers une archive", fragile = "Fragile", casse = "Cassé", illisible = "Illisible" }
    enum Genre: String { case alias = "Alias", lien = "Lien", favori = "Favori du Finder" }

    struct Porte: Equatable {
        var nom: String      // nom affiché, identique dans les deux rangements
        var chemin: String   // ~/<org>/<nom> : l'adresse qui ne change pas
        var cible: String    // adresse réelle du moment dans CloudStorage
    }

    struct Item: Identifiable {
        let id = UUID()
        var genre: Genre
        var chemin: String        // le raccourci lui-même ; pour un favori : son nom
        var cible: String         // adresse enregistrée dans le raccourci (« » si inconnue)
        var etat: Etat
        var nouvelle: String?     // nouvelle cible proposée, vérifiée, passant par une porte
        var selected = false
        var parNom = false        // retrouvé seulement par son nom : proposé, mais pas coché d'office
        var raison: String?       // pourquoi aucune nouvelle cible n'a été trouvée
        var nom: String { (chemin as NSString).lastPathComponent }
    }

    static let marque = "/Library/CloudStorage/"
    static let dossierLiens = Paths.home + "/.raccourcis-onedrive"
    /// Jamais parcourus pour chercher des portes (et le Bureau ou Documents feraient demander l'accès).
    static let dossiersStandard: Set<String> = ["Applications", "Desktop", "Documents", "Downloads", "Library",
                                                "Movies", "Music", "Pictures", "Public"]

    static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// Morceaux d'une adresse après CloudStorage : [emplacement, dossier, …].
    static func morceaux(_ chemin: String) -> [String]? {
        guard let r = chemin.range(of: marque) else { return nil }
        return chemin[r.upperBound...].components(separatedBy: "/").filter { !$0.isEmpty }
    }

    static func estPartageAncien(_ emplacement: String) -> Bool {
        let n = emplacement.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return n.contains("bibliothequespartagees") || n.contains("sharedlibraries")
    }

    /// « Site - Bibliothèque » tel que OneDrive l'écrit dans le nouveau rangement :
    /// sans espaces, et sans « Documents » (bibliothèque par défaut).
    static func compact(_ nomAffiche: String) -> String {
        var parts = nomAffiche.components(separatedBy: " - ")
        if parts.count > 1, parts.last == "Documents" { parts.removeLast() }
        return nfc(parts.joined(separator: "-").replacingOccurrences(of: " ", with: ""))
    }

    // MARK: Portes

    static func portes(home: String = Paths.home) -> [Porte] {
        let fm = FileManager.default
        var out: [Porte] = []
        func ajouter(_ p: String) {
            guard isSymlink(p), let d = try? fm.destinationOfSymbolicLink(atPath: p), let m = morceaux(d) else { return }
            let nom = (p as NSString).lastPathComponent
            if m.count == 1 && estPartageAncien(m[0]) {
                // ancien rangement : ~/<org> mène à « Bibliothèques partagées », une porte par dossier dedans
                let noms = avecDelai(15) { children(d) } ?? []
                out += noms.filter { !$0.hasPrefix(".") && $0 != "Icon\r" }
                    .map { Porte(nom: $0, chemin: p + "/" + $0, cible: d + "/" + $0) }
                // ~/<org> lui-même est aussi refait par OneDrive : ce n'est pas un raccourci fragile
                out.append(Porte(nom: nom, chemin: p, cible: d))
            } else if m.count == 1 || (m.count == 2 && estPartageAncien(m[0])) {
                out.append(Porte(nom: nom, chemin: p, cible: d))
            }
        }
        for n in children(home) where !n.hasPrefix(".") && !dossiersStandard.contains(n) {
            let p = home + "/" + n
            if isSymlink(p) { ajouter(p) } else if isDirectory(p) { children(p).forEach { ajouter(p + "/" + $0) } }
        }
        return out.filter { Emplacement.mene($0.chemin) }   // un lien mort, ou vers une archive, n'est pas une porte
    }

    /// Nouvelle adresse d'une cible CloudStorage, en passant par une porte. nil si aucune ne correspond.
    static func nouvelleCible(_ cible: String, portes: [Porte]) -> String? {
        guard var reste = morceaux(cible), !reste.isEmpty else { return nil }
        // « OneDrive-… (01-02-2026 10:30) » : archive d'un ancien emplacement, même contenu
        let emplacement = nfc(replace(reste.removeFirst(), " \\([0-9]{2}-[0-9]{2}-[0-9]{4}[^)]*\\)$", ""))
        func via(_ p: Porte, _ r: [String]) -> String { ([p.chemin] + r).joined(separator: "/") }
        // 1. l'emplacement est celui d'une porte actuelle
        for p in portes {
            guard let m = morceaux(p.cible)?.map(nfc), m.first == emplacement else { continue }
            if m.count == 1 { return via(p, reste) }
            if m.count == 2, reste.first.map(nfc) == m[1] { return via(p, Array(reste.dropFirst())) }
        }
        // 2. ancien rangement : le premier dossier porte le nom affiché de la bibliothèque
        if estPartageAncien(emplacement), let premier = reste.first,
           let p = portes.first(where: { nfc($0.nom) == nfc(premier) }) {
            return via(p, Array(reste.dropFirst()))
        }
        // 3. nouveau rangement (« OneDrive-<org>–<SiteBibliothèque> ») disparu après un retour en arrière
        if let t = emplacement.range(of: "–"),
           let p = portes.first(where: { compact($0.nom) == String(emplacement[t.upperBound...]) }) {
            return via(p, reste)
        }
        return nil
    }

    /// Cible choisie à la main : par une porte si possible, sinon telle quelle.
    static func parUnePorte(_ choisi: String, portes: [Porte]) -> String {
        guard !passeParUnePorte(choisi, portes), let n = nouvelleCible(choisi, portes: portes),
              Emplacement.mene(n) else { return choisi }
        return n
    }

    static func passeParUnePorte(_ cible: String, _ portes: [Porte]) -> Bool {
        portes.contains { cible == $0.chemin || cible.hasPrefix($0.chemin + "/") }
            || cible.hasPrefix(dossierLiens + "/")
    }

    // MARK: Inventaire

    /// Adresse enregistrée dans un alias ou un lien, lue SANS l'ouvrir (aucun risque de blocage).
    static func cibleEnregistree(_ path: String) -> (genre: Genre, cible: String)? {
        if isSymlink(path) {
            guard let d = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
            return (.lien, d.hasPrefix("/") ? d : (path as NSString).deletingLastPathComponent + "/" + d)
        }
        let u = URL(fileURLWithPath: path)
        guard (try? u.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
              let bm = try? URL.bookmarkData(withContentsOf: u),
              let p = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bm)?.path else { return nil }
        return (.alias, p)
    }

    /// Là où macOS ouvre vraiment cet alias : il suit le dossier déplacé, pas seulement l'adresse enregistrée.
    static func suivi(_ alias: String) -> String? {
        avecDelai(15) { () -> String? in
            guard let bm = try? URL.bookmarkData(withContentsOf: URL(fileURLWithPath: alias)) else { return nil }
            var perime = false
            return (try? URL(resolvingBookmarkData: bm, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &perime))?.path
        } ?? nil
    }

    static func classer(genre: Genre, chemin: String, cible: String, portes: [Porte]) -> Item {
        let reelle = Emplacement.deplier(cible)
        let la = Emplacement.existe(cible)
        let vivant = Emplacement.racine(reelle).map(Emplacement.vivant) ?? true   // hors CloudStorage : pas notre affaire
        let etat: Etat
        switch (la, vivant) {
        case (nil, _), (true?, nil): etat = .illisible
        case (false?, _): etat = .casse
        case (true?, false?): etat = .archive
        case _ where genre == .alias && suivi(chemin).flatMap(Emplacement.racine).map(Emplacement.vivant) == .some(.some(false)): etat = .archive
        default: etat = passeParUnePorte(cible, portes) || reelle == cible && Emplacement.racine(cible) == nil ? .ok : .fragile
        }
        if etat == .ok { return Item(genre: genre, chemin: chemin, cible: cible, etat: .ok) }
        // un ancien emplacement peut ne jamais répondre alors que le nouveau marche : on le propose quand même
        let n = nouvelleCible(reelle, portes: portes).flatMap { Emplacement.mene($0) ? $0 : nil }
        return Item(genre: genre, chemin: chemin, cible: cible, etat: etat, nouvelle: n, selected: n != nil && etat != .illisible)
    }

    /// Lien que OneDrive pose lui-même dans le dossier personnel : mort, c'est à lui de le refaire, pas à nous.
    static func lienDeOneDrive(_ nom: String, _ cible: String) -> Bool {
        guard let m = morceaux(cible), m.count == 1 else { return false }
        return estPartageAncien(m[0]) || nom.hasPrefix("OneDrive - ")
    }

    /// Tous les raccourcis qui visent OneDrive. Lecture seule.
    static func inventaire(progress: @escaping (String) -> Void = { _ in }) -> [Item] {
        Emplacement.oublierMuets()
        let ps = portes()
        Diag.info("raccourcis", "\(ps.count) porte(s) : " + ps.map { "\(display($0.chemin)) → \(display($0.cible))" }.joined(separator: " | "))
        var out: [Item] = []
        for d in [Paths.home + "/Desktop", Paths.home + "/Documents", Paths.home] {
            progress("Raccourcis de « \(display(d)) »… (si macOS demande l'accès au dossier, cliquez sur Autoriser)")
            // long délai : macOS attend peut-être que quelqu'un clique sur « Autoriser »
            guard let noms = avecDelai(120, { try? FileManager.default.contentsOfDirectory(atPath: d) }) ?? nil else {
                out.append(Item(genre: .lien, chemin: d, cible: "", etat: .illisible))
                continue
            }
            for n in noms.sorted() where !n.hasPrefix(".") {
                let p = d + "/" + n
                guard !ps.contains(where: { $0.chemin == p }), let (genre, cible) = cibleEnregistree(p),
                      Emplacement.deplier(cible).contains(marque + "OneDrive") || passeParUnePorte(cible, ps),
                      !(d == Paths.home && genre == .lien && lienDeOneDrive(n, cible)) else { continue }
                out.append(classer(genre: genre, chemin: p, cible: cible, portes: ps))
            }
        }
        // ceux dont l'adresse ne se déduit pas : on cherche vraiment, comme on le ferait à la main
        var recherche: Recherche?
        func completer(_ items: inout [Item]) {
            for i in items.indices where [.casse, .archive].contains(items[i].etat) && items[i].nouvelle == nil {
                let r = recherche ?? Recherche(portes: ps, emplacements: Recherche.emplacements(), progress: progress)
                recherche = r
                r.completer(&items[i])
            }
        }
        completer(&out)
        progress("Favoris de la barre latérale du Finder…")
        var favs = favoris(portes: ps, fichiers: out)
        completer(&favs)
        out += favs
        for i in out { Diag.detail("raccourcis", "\(i.etat.rawValue) \(i.genre.rawValue) \(display(i.chemin)) → \(display(i.cible))" + (i.nouvelle.map { " ; proposé : \(display($0))" } ?? "")) }
        return out
    }

    // MARK: Barre latérale du Finder
    // Le fichier des favoris est protégé ; cette vieille porte d'Apple (dépréciée) marche encore sous macOS 26 et 27.

    static func listeFavoris() -> LSSharedFileList? {
        LSSharedFileListCreate(nil, kLSSharedFileListFavoriteItems.takeUnretainedValue(), nil)?.takeRetainedValue()
    }

    static func elements(_ l: LSSharedFileList) -> [(item: LSSharedFileListItem, nom: String, chemin: String?)] {
        let items = (LSSharedFileListCopySnapshot(l, nil)?.takeRetainedValue() as? [LSSharedFileListItem]) ?? []
        let sansRienOuvrir = UInt32(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
        return items.map { it in
            let nom = LSSharedFileListItemCopyDisplayName(it).takeRetainedValue() as String
            let url = LSSharedFileListItemCopyResolvedURL(it, sansRienOuvrir, nil)?.takeRetainedValue() as URL?
            return (it, nom, url?.path)
        }
    }

    static func favoris(portes ps: [Porte], fichiers: [Item]) -> [Item] {
        guard let l = listeFavoris() else { return [] }
        var out: [Item] = []
        for f in elements(l) {
            if let c = f.chemin {
                guard c.contains(marque + "OneDrive") || passeParUnePorte(c, ps) else { continue }
                out.append(classer(genre: .favori, chemin: f.nom, cible: c, portes: ps))
                continue
            }
            // Favori mort : macOS ne dit plus où il menait. On le retrouve par son nom : une porte,
            // un raccourci du même nom, ou un dossier juste sous une porte. Sans piste, on n'en parle
            // pas : il peut s'agir d'un serveur éteint, sans rapport avec OneDrive.
            // ponytail: recherche sur un seul niveau ; plus profond = favori à refaire à la main.
            let nom = nfc(f.nom)
            var cible = ps.first { nfc($0.nom) == nom }?.chemin
            var parNom = false
            if cible == nil, let i = fichiers.first(where: { nfc($0.nom) == nom }) {
                cible = i.nouvelle ?? (i.etat == .ok ? i.cible : nil)
                parNom = i.parNom   // le doute sur le raccourci vaut aussi pour le favori
            }
            if cible == nil {
                for p in ps {
                    guard let noms = avecDelai(15, { children(p.chemin) }) else { continue }
                    if let n = noms.first(where: { nfc($0) == nom }) { cible = p.chemin + "/" + n; break }
                }
            }
            guard let c = cible, Emplacement.mene(c),
                  avecDelai(15, { isDirectory(URL(fileURLWithPath: c).resolvingSymlinksInPath().path) }) == true else { continue }
            out.append(Item(genre: .favori, chemin: f.nom, cible: "", etat: .casse, nouvelle: c, selected: !parNom, parNom: parNom))
        }
        return out
    }

    // MARK: Réparation

    /// Refait les raccourcis choisis. Rien n'est supprimé : l'ancien raccourci est mis de côté.
    static func reparer(_ items: [Item], journal: Journal, rangement: String = Paths.support + "/raccourcis remplacés") -> [String] {
        let fm = FileManager.default
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let cote = rangement + "/" + f.string(from: Date())
        return items.map { i in
            guard let cible = i.nouvelle else { return "Pas de nouvelle cible : \(i.nom)" }
            guard Emplacement.mene(cible) else { return "La nouvelle cible n'est pas dans un dossier synchronisé, rien changé : \(i.nom)" }
            if i.genre == .favori { return reparerFavori(i.chemin, cible: cible, journal: journal) }
            // la liste peut dater : on ne déplace que le raccourci qu'elle montrait, jamais un fichier mis là depuis
            guard let la = cibleEnregistree(i.chemin), la.genre == i.genre, la.cible == i.cible else {
                return "A changé depuis la recherche, rien fait : \(i.nom). Cliquez sur « Chercher à nouveau »."
            }
            // l'ancien part de côté d'abord ; on n'écrit jamais sur un nom occupé (écrire à travers un lien écrirait dans OneDrive)
            guard Actions.move(i.chemin, Actions.unique(cote + "/" + i.nom), action: "raccourci", library: "Raccourcis", journal: journal)
            else { return "Échec, rien changé : \(display(i.chemin))" }
            func remettre() -> String {
                Actions.undo(journal.undoable().filter { $0.from == i.chemin }.prefix(1).map { $0 }, journal: journal).first
                    ?? "L'ancien raccourci est dans « \(display(cote)) »."
            }
            guard !exists(i.chemin), !isSymlink(i.chemin) else {   // recréé entre-temps par autre chose que nous : on n'y touche pas
                return "Un autre élément a pris la place de \(display(i.chemin)) : l'ancien raccourci est gardé, voir l'Historique."
            }
            do { try fm.createSymbolicLink(atPath: i.chemin, withDestinationPath: cible) }
            catch { return "Échec de la création de \(display(i.chemin)) : \(Diag.describe(error)). " + remettre() }
            journal.note("RACCOURCI refait : \(display(i.chemin)) — avant : \(display(i.cible)) — maintenant : \(display(cible))")
            if Emplacement.mene(i.chemin) { return "Refait : \(display(i.chemin))" }
            // il ne mène pas à un dossier vivant : on remet l'ancien
            return "Ne mène pas à un dossier synchronisé : \(i.nom). " + remettre()
        }
    }

    static func reparerFavori(_ nom: String, cible: String, journal: Journal) -> String {
        let fm = FileManager.default
        // macOS garde tel quel un favori qui vise un lien de premier niveau, mais remplace par l'adresse
        // réelle (celle qui casse) un sous-dossier atteint à travers un lien : on lui donne donc un lien à lui.
        var vise = cible
        if !isSymlink(cible) {
            // le nom du favori devient un nom de fichier : il ne doit pas pouvoir sortir du dossier
            let fichier = nom.replacingOccurrences(of: "/", with: ":")
            guard !fichier.isEmpty, fichier != ".", fichier != ".." else { return "Nom de favori inutilisable : « \(nom) »" }
            vise = dossierLiens + "/" + fichier
            do {
                try fm.createDirectory(atPath: dossierLiens, withIntermediateDirectories: true)
                if isSymlink(vise) { try fm.removeItem(atPath: vise) }   // un ancien lien à nous
                guard !exists(vise) else { return "Nom déjà pris dans \(display(dossierLiens)) : \(nom)" }
                try fm.createSymbolicLink(atPath: vise, withDestinationPath: cible)
            } catch { return "Échec du lien pour le favori « \(nom) » : \(Diag.describe(error))" }
        }
        guard let l = listeFavoris(), let ancien = elements(l).first(where: { nfc($0.nom) == nfc(nom) }) else {
            return "Favori introuvable : \(nom)"
        }
        let avant = Set(elements(l).compactMap(\.chemin))
        // dictionnaire et tableau VIDES obligatoires (pas nil), sinon l'ajout est ignoré
        _ = LSSharedFileListInsertItemURL(l, ancien.item, nom as CFString, nil, URL(fileURLWithPath: vise) as CFURL,
                                          [:] as CFDictionary, [] as CFArray)
        // l'ancien n'est retiré qu'une fois le nouveau bien en place
        guard let l2 = listeFavoris() else { return "Favori « \(nom) » : relecture impossible, l'ancien est laissé en place." }
        let apres = elements(l2)
        let garde = apres.contains { $0.chemin == vise }                               // macOS a gardé notre lien
        guard garde || apres.contains(where: { $0.chemin.map { !avant.contains($0) } == true }) else {
            return "Favori « \(nom) » : l'ajout n'a pas pris, l'ancien est laissé en place."
        }
        let vieux = apres.first { nfc($0.nom) == nfc(nom) && $0.chemin == ancien.chemin }
        let retire = vieux.map { LSSharedFileListItemRemove(l2, $0.item) == noErr } ?? false
        journal.note("FAVORI refait : « \(nom) » — avant : \(ancien.chemin.map(display) ?? "introuvable") — maintenant : \(display(vise)) → \(display(cible))")
        if !retire { return "Favori « \(nom) » ajouté, mais l'ancien n'a pas pu être retiré (il est en double)." }
        return garde ? "Favori refait : \(nom)"
                     : "Favori « \(nom) » refait, mais macOS a gardé l'adresse réelle : il pourra recasser au prochain changement."
    }
}
