import Foundation

/// Retrouve la cible d'un raccourci cassé quand elle ne se déduit pas de son adresse : lien OneDrive absent,
/// bibliothèque au nom écrit autrement, dossier déplacé. Lecture seule, chaque attente est limitée.
final class Recherche {
    typealias Porte = Raccourcis.Porte
    private let portes: [Porte]
    private let racines: [Porte]
    private let progress: (String) -> Void
    private let delai: TimeInterval
    private lazy var index = construireIndex()

    /// Emplacements que OneDrive synchronise vraiment, jamais les archives : utiles quand OneDrive n'a pas (re)créé ses liens.
    static func emplacements(cloud: String = Paths.cloud) -> [Porte] {
        (avecDelai(15) { children(cloud) } ?? []).flatMap { n -> [Porte] in
            let p = cloud + "/" + n
            guard n.hasPrefix("OneDrive"), Emplacement.vivant(p) == true else { return [] }
            if Raccourcis.estPartageAncien(n) {
                return (avecDelai(15) { children(p) } ?? []).filter { !$0.hasPrefix(".") && $0 != "Icon\r" }
                    .map { Porte(nom: $0, chemin: p + "/" + $0, cible: p + "/" + $0) }
            }
            return [Porte(nom: n.range(of: "–").map { String(n[$0.upperBound...]) } ?? n, chemin: p, cible: p)]
        }
    }

    init(portes: [Porte], emplacements: [Porte], delai: TimeInterval = 60, progress: @escaping (String) -> Void = { _ in }) {
        self.portes = portes
        self.progress = progress
        self.delai = delai
        // ni le dossier de l'organisation (il contient les autres), ni un emplacement déjà atteint par une porte
        let utiles = portes.filter { p in !portes.contains { $0.chemin.hasPrefix(p.chemin + "/") } }
        let directs = emplacements.filter { e in !utiles.contains { Raccourcis.nfc($0.cible) == Raccourcis.nfc(e.chemin) } }
        racines = (utiles + directs).filter { r in avecDelai(15) { exists(r.chemin) } == true }
        Diag.info("raccourcis", "recherche dans : " + racines.map { display($0.chemin) }.joined(separator: " | "))
    }

    /// Même bibliothèque malgré l'écriture : « Site - Documents », « Site », « Site-Espacecommun »…
    static func cle(_ nom: String) -> String {
        let parts = Raccourcis.compact(nom).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(parts.unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// Nom de fichier comparable : accents, casse, et espace final que OneDrive remplace par U+F028.
    static func cleNom(_ n: String) -> String {
        Raccourcis.nfc(n).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " \u{F028}"))
    }

    /// Découpe une adresse enregistrée : bibliothèque (nil pour l'espace personnel) et chemin à l'intérieur.
    private func decouper(_ cible: String) -> (bibliotheque: String?, reste: [String]) {
        if var m = Raccourcis.morceaux(Emplacement.deplier(cible)), !m.isEmpty {
            let e = Raccourcis.nfc(replace(m.removeFirst(), " \\([0-9]{2}-[0-9]{2}-[0-9]{4}[^)]*\\)$", ""))
            if Raccourcis.estPartageAncien(e) { return m.isEmpty ? (nil, []) : (m.removeFirst(), m) }
            return (e.range(of: "–").map { String(e[$0.upperBound...]) }, m)
        }
        return (nil, [(cible as NSString).lastPathComponent])
    }

    /// Les dossiers qui sont cette bibliothèque. `sures` : c'est un emplacement OneDrive à ce nom ;
    /// sinon, un simple dossier de l'espace personnel qui lui ressemble, à faire vérifier.
    private func bibliotheques(_ nom: String) -> (dossiers: [Porte], sures: Bool) {
        let k = Self.cle(nom)
        let exactes = racines.filter { Self.cle($0.nom) == k }
        if !exactes.isEmpty { return (exactes, true) }
        guard Raccourcis.compact(nom).contains("-") else { return ([], false) }   // « Site » seul : trop vague pour la suite
        // emplacement au nom complet, sans le tiret long : « OneDrive-Site-Bibliothèque »
        let completes = racines.filter { $0.nom.hasPrefix("OneDrive-") && Self.cle($0.nom).hasSuffix(k) }
        if !completes.isEmpty { return (completes, true) }
        // ajoutée comme raccourci dans l'espace personnel : un dossier « Site - Bibliothèque » ou « Bibliothèque »
        let courte = Self.cle(nom.components(separatedBy: " - ").last ?? nom)
        let dedans = racines.filter { $0.nom.hasPrefix("OneDrive") }.flatMap { r in
            (avecDelai(15) { children(r.chemin) } ?? []).map { Porte(nom: $0, chemin: r.chemin + "/" + $0, cible: r.chemin + "/" + $0) }
        }
        let longues = dedans.filter { Self.cle($0.nom) == k }
        return (longues.isEmpty ? dedans.filter { Self.cle($0.nom) == courte } : longues, false)
    }

    private func existe(_ p: String) -> Bool { Emplacement.mene(p) }

    /// Le dossier synchronisé qui correspond à une archive (ou à une bibliothèque rangée dedans). nil au moindre doute.
    func vraiDossier(de archive: String) -> String? {
        let (bib, _) = decouper(archive)
        if let b = bib {
            let (d, sures) = bibliotheques(b)
            return sures && d.count == 1 ? d[0].chemin : nil
        }
        let nom = Raccourcis.nfc(replace((archive as NSString).lastPathComponent, " \\([0-9]{2}-[0-9]{2}-[0-9]{4}[^)]*\\)$", ""))
        return racines.first { r in
            Emplacement.racine(Emplacement.deplier(r.chemin)).map { Raccourcis.nfc(($0 as NSString).lastPathComponent) == nom } == true
        }?.chemin
    }

    func trouver(_ cible: String) -> (chemin: String, parNom: Bool)? {
        let (bib, reste) = decouper(cible)
        // 1. la même bibliothèque, écrite autrement
        let (memes, sures) = bib.map(bibliotheques) ?? ([], false)
        if memes.count == 1 {
            let p = ([memes[0].chemin] + reste).joined(separator: "/")
            if existe(p) { return (p, !sures) }
        }
        // synchronisée à plusieurs endroits : la plus récente, à vérifier
        if sures, memes.count > 1 {
            let ok = memes.filter { existe(([$0.chemin] + reste).joined(separator: "/")) }
            return Emplacement.plusRecent(ok).map { (([$0.chemin] + reste).joined(separator: "/"), true) }
        }
        guard let dernier = reste.last else { return nil }
        // 2. le même chemin complet, dans un seul des emplacements
        let complets = racines.map { ([$0.chemin] + reste).joined(separator: "/") }.filter(existe)
        // ce n'est pas l'emplacement d'origine : même chemin, mais peut-être une autre bibliothèque, donc à vérifier
        if complets.count == 1 { return (complets[0], true) }
        if complets.count > 1 { return nil }   // plusieurs possibles : on ne choisit pas à la place de l'utilisateur
        // 3. par le nom, en gardant celui dont les dossiers parents ressemblent le plus à l'ancien chemin
        let voulu = Array(reste.map(Self.cleNom).reversed())
        func ressemblance(_ p: String) -> Int {
            zip(voulu, p.components(separatedBy: "/").reversed().map(Self.cleNom)).prefix { $0 == $1 }.count
        }
        let notes = (index.noms[Self.cleNom(dernier)] ?? []).map { ($0, ressemblance($0)) }
        guard let mieux = notes.map(\.1).max() else { return nil }
        let gagnants = notes.filter { $0.1 == mieux }
        // recherche interrompue : un autre du même nom a pu nous échapper, il faut au moins le même dossier parent
        guard gagnants.count == 1, index.complet || mieux >= 2 else { return nil }
        return (gagnants[0].0, true)
    }

    /// Complète un raccourci cassé : nouvelle cible, ou la raison précise de l'échec.
    func completer(_ i: inout Raccourcis.Item) {
        progress("Recherche de « \(i.nom) » dans OneDrive…")
        // macOS suit parfois lui-même un dossier déplacé (l'alias garde son numéro, pas seulement son adresse)
        if i.genre == .alias {
            if let s = Raccourcis.suivi(i.chemin), existe(s) {   // il peut aussi l'avoir suivi dans une archive : `existe` le refuse
                i.nouvelle = Raccourcis.parUnePorte(s, portes: portes)
                i.selected = true
                return
            }
        }
        if let t = trouver(i.cible) {
            i.nouvelle = t.chemin
            i.parNom = t.parNom
            i.selected = !t.parNom
            return
        }
        let (bib, _) = decouper(i.cible)
        if racines.isEmpty {
            i.raison = "OneDrive n'a aucun dossier sur ce Mac : connectez-le, attendez qu'il charge, puis « Chercher à nouveau »."
        } else if let b = bib, bibliotheques(b).dossiers.isEmpty {
            i.raison = "« \(b) » n'est pas synchronisée sur ce Mac : « Vérifier » puis « Réparer » la remettent, ensuite « Chercher à nouveau »."
        } else if i.etat == .archive {
            i.raison = "Mène à une archive qui n'est plus synchronisée, et rien d'équivalent dans OneDrive. « Vérifier » liste ce qui n'est que dans l'archive."
        } else {
            i.raison = "Introuvable dans OneDrive : supprimé, renommé, ou plusieurs portent ce nom. Montrez-le avec « Choisir… »."
        }
        Diag.info("raccourcis", "non retrouvé : \(display(i.chemin)) → \(display(i.cible)) ; \(i.raison ?? "")")
    }

    // MARK: Liste de tout ce que contient OneDrive (noms seulement, aucun fichier n'est téléchargé)

    private final class Releve {
        private let verrou = NSLock()
        private var noms: [String: [String]] = [:]
        private var fini = false, arret = false
        private(set) var total = 0
        func ajouter(_ cle: String, _ p: String) -> Bool {
            verrou.lock(); defer { verrou.unlock() }
            if arret { return false }
            noms[cle, default: []].append(p); total += 1
            return total < 300_000
        }
        func terminer() { verrou.lock(); fini = true; verrou.unlock() }
        func fermer() -> (noms: [String: [String]], complet: Bool) {
            verrou.lock(); defer { verrou.unlock() }
            arret = true
            return (noms, fini)
        }
    }

    private func construireIndex() -> (noms: [String: [String]], complet: Bool) {
        progress("Recherche dans tout OneDrive (une minute au plus)…")
        let r = Releve(), depart = racines.map(\.chemin)
        _ = avecDelai(delai) {
            var file = depart, i = 0, lu = true
            while i < file.count {
                let d = file[i]; i += 1
                guard let noms = try? FileManager.default.contentsOfDirectory(atPath: d) else { lu = false; continue }
                for n in noms where !n.hasPrefix(".") {
                    let p = d + "/" + n
                    guard r.ajouter(Self.cleNom(n), p) else { return }
                    if !isSymlink(p) && isDirectory(p) { file.append(p) }
                }
            }
            if lu { r.terminer() }
        }
        let x = r.fermer()
        Diag.info("raccourcis", "liste de OneDrive : \(x.noms.values.reduce(0) { $0 + $1.count }) élément(s), complète : \(x.complet)")
        return x
    }
}
