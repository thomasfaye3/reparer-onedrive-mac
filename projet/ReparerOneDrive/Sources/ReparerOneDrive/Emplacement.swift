import Foundation

/// Un dossier de CloudStorage n'est une bonne destination que si OneDrive le synchronise VRAIMENT :
/// macOS pose une étiquette sur les emplacements vivants et l'enlève des archives. Sans ce contrôle,
/// des raccourcis ont été refaits vers une archive, où le travail enregistré ne part jamais en ligne.
enum Emplacement {
    static let etiquette = "com.apple.file-provider-domain-id"

    /// « OneDrive-… (01-02-2026 10:30) » : ancien contenu mis de côté par macOS.
    static func nomArchive(_ nom: String) -> Bool {
        nom.range(of: " \\([0-9]{2}-[0-9]{2}-[0-9]{4}", options: .regularExpression) != nil
    }

    private static let verrou = NSLock()
    private static var muets: [String: Date] = [:]

    /// Limite de temps, et un emplacement qui n'a pas répondu n'est pas redemandé avant une minute :
    /// sinon chaque raccourci attendrait 15 s et bloquerait un fil de plus.
    static func demander<T>(_ racine: String, _ travail: @escaping () -> T) -> T? {
        verrou.lock()
        let recent = muets[racine].map { Date().timeIntervalSince($0) < 60 } ?? false
        verrou.unlock()
        if recent { return nil }
        let r = avecDelai(15, travail)
        if r == nil { verrou.lock(); muets[racine] = Date(); verrou.unlock() }
        return r
    }

    /// Nouvelle recherche : on redonne sa chance à chaque emplacement.
    static func oublierMuets() { verrou.lock(); muets = [:]; verrou.unlock() }

    /// Le chemin existe ? nil = pas de réponse.
    static func existe(_ chemin: String) -> Bool? { demander(racine(deplier(chemin)) ?? "/") { exists(chemin) } }

    /// nil = pas de réponse de macOS : on ne conclut rien.
    static func vivant(_ racine: String) -> Bool? {
        if nomArchive((racine as NSString).lastPathComponent) { return false }
        let lu = demander(racine) { () -> Bool? in
            if let v = xattr(racine, etiquette) { return v.hasPrefix("com.microsoft.OneDrive") }   // « .FileProvider/ », « -mac.FileProvider/ »…
            // une erreur de lecture n'est pas une absence d'étiquette
            return getxattr(racine, etiquette, nil, 0, 0, 0) < 0 && errno != ENOATTR && errno != ENOENT ? nil : false
        }
        return lu ?? nil
    }

    /// Dossier de premier niveau dans CloudStorage, d'après l'adresse.
    static func racine(_ chemin: String) -> String? {
        guard let r = chemin.range(of: Raccourcis.marque),
              let e = chemin[r.upperBound...].components(separatedBy: "/").first, !e.isEmpty else { return nil }
        return String(chemin[..<r.upperBound]) + e
    }

    /// Suit les liens du chemin, même morts, jusqu'à CloudStorage, sans jamais y entrer (aucun blocage possible).
    static func deplier(_ chemin: String) -> String {
        var p = chemin
        for _ in 0..<10 where !p.contains(Raccourcis.marque) {
            let c = p.components(separatedBy: "/").filter { !$0.isEmpty }
            var base = "", suite: String?
            for (i, n) in c.enumerated() {
                let parent = base
                base += "/" + n
                guard isSymlink(base), let d = try? FileManager.default.destinationOfSymbolicLink(atPath: base) else { continue }
                let absolu = d.hasPrefix("/") ? d : parent.isEmpty ? "/" + d
                    : URL(fileURLWithPath: d, relativeTo: URL(fileURLWithPath: parent, isDirectory: true)).standardized.path
                suite = ([absolu] + c[(i + 1)...]).joined(separator: "/")
                break
            }
            guard let s = suite else { return p }
            p = s
        }
        return p
    }

    /// Même bibliothèque synchronisée à plusieurs endroits : l'emplacement relié à OneDrive le plus récemment.
    /// D'après la création du dossier racine, jamais la date des fichiers (une archive peut en contenir de récents).
    /// nil si rien ne les départage.
    static func plusRecent(_ lieux: [Raccourcis.Porte]) -> Raccourcis.Porte? {
        if lieux.count < 2 { return lieux.first }
        let dates = lieux.map { l in
            racine(deplier(l.chemin)).flatMap { r in
                avecDelai(15) { (try? FileManager.default.attributesOfItem(atPath: r))?[.creationDate] as? Date } ?? nil
            }
        }
        let connues = dates.compactMap { $0 }
        guard connues.count == lieux.count, let max = connues.max(), connues.filter({ $0 == max }).count == 1 else { return nil }
        return dates.firstIndex(of: max).map { lieux[$0] }
    }

    /// Le chemin existe et mène dans un dossier que OneDrive synchronise.
    static func mene(_ chemin: String) -> Bool {
        guard let r = racine(deplier(chemin)), vivant(r) == true else { return false }
        return existe(chemin) == true
    }
}

/// Compare les anciennes archives avec les vrais dossiers : un fichier enregistré dans une archive
/// n'est jamais envoyé en ligne. Lecture seule, rien n'est copié ni supprimé.
enum Archives {
    struct Ecart { var chemin: String; var date: Date; var quoi: String }
    struct Resultat {
        var total = 0
        var ecarts: [Ecart] = []
        var complet = true
        var sansVraiDossier: [String] = []
    }

    static func toutes(cloud: String = Paths.cloud) -> [String] {
        children(cloud).filter { $0.hasPrefix("OneDrive") }.map { cloud + "/" + $0 }
            .filter { isDirectory($0) && Emplacement.vivant($0) == false }
    }

    static func comparer(_ archives: [String], recherche: Recherche, delai: TimeInterval = 120) -> Resultat {
        var r = Resultat()
        let fin = Date().addingTimeInterval(delai)
        var misDeCote = Date.distantFuture   // date écrite dans le nom de l'archive en cours
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd-MM-yyyy HH:mm"
        func lire(_ d: String) -> [String]? { avecDelai(15) { try? FileManager.default.contentsOfDirectory(atPath: d) } ?? nil }
        func ignorer(_ n: String) -> Bool { [".DS_Store", ".localized", ".Trash", "Icon\r"].contains(n) || n.hasPrefix("~$") || n.hasPrefix("._") }

        /// `vrai` nil : ce dossier n'existe pas dans le vrai emplacement, tout son contenu est donc absent.
        func parcourir(_ archive: String, _ vrai: String?) {
            guard Date() < fin, let noms = lire(archive) else { r.complet = false; return }
            var enFace: [String: String] = [:]
            if let v = vrai {
                // une liste qu'on n'a pas pu lire en entier donnerait de faux absents : on passe
                guard let l = lire(v) else { r.complet = false; return }
                for n in l { enFace[Recherche.cleNom(n)] = v + "/" + n }
            }
            for n in noms.sorted() where !ignorer(n) {
                let p = archive + "/" + n, face = enFace[Recherche.cleNom(n)]
                var st = stat()
                // « en ligne uniquement » : le contenu n'est pas dans l'archive, il n'y a rien à y récupérer
                guard lstat(p, &st) == 0 else { r.complet = false; continue }
                guard st.st_flags & 0x4000_0000 == 0 else { continue }
                if st.st_mode & S_IFMT == S_IFDIR { parcourir(p, face); continue }
                guard st.st_mode & S_IFMT == S_IFREG else { continue }
                r.total += 1
                let date = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                guard let f = face else { r.ecarts.append(Ecart(chemin: p, date: date, quoi: "absent de OneDrive")); continue }
                var sf = stat()
                guard lstat(f, &sf) == 0 else { r.complet = false; continue }
                let ecart = st.st_mtimespec.tv_sec - sf.st_mtimespec.tv_sec
                if ecart > 2 { r.ecarts.append(Ecart(chemin: p, date: date, quoi: "plus récent dans l'archive")) }
                // un collègue a pu modifier le même fichier en ligne depuis : la version de l'archive n'y est pas pour autant
                else if st.st_size != sf.st_size || ecart < -2 && date > misDeCote { r.ecarts.append(Ecart(chemin: p, date: date, quoi: "différent de celui de OneDrive")) }
            }
        }

        for a in archives {
            let nom = (a as NSString).lastPathComponent
            misDeCote = nom.range(of: "[0-9]{2}-[0-9]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}", options: .regularExpression)
                .flatMap { f.date(from: String(nom[$0])) } ?? .distantFuture
            if Raccourcis.estPartageAncien(nom) {   // ancien rangement : un dossier par bibliothèque à l'intérieur
                guard let libs = lire(a) else { r.complet = false; continue }
                for l in libs.sorted() where !ignorer(l) && isDirectory(a + "/" + l) {
                    if let v = recherche.vraiDossier(de: a + "/" + l) { parcourir(a + "/" + l, v) } else { r.sansVraiDossier.append(l) }
                }
            } else if let v = recherche.vraiDossier(de: a) { parcourir(a, v) } else { r.sansVraiDossier.append(nom) }
        }
        r.ecarts.sort { $0.date > $1.date }
        return r
    }
}
