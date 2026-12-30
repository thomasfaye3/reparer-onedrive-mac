import Foundation

/// Mémoire de pannes : ce qu'on a appris en dépannant OneDrive sur Mac, rangé
/// « signe dans les journaux → explication → remède ». Tout vit dans l'app,
/// aucun fichier à côté. Ajouter une panne connue = ajouter une entrée ici.
struct Panne {
    enum Remede { case redemarrer, remiseAZero }
    let signe: String        // texte cherché dans les journaux SyncEngine-*.odl de OneDrive
    let seuil: Int           // à partir de combien d'occurrences c'est une panne
    let titre: String
    let explication: String
    let remede: Remede
}

enum Pannes {
    static let connues: [Panne] = [
        Panne(signe: "HandlePlaceholderUnexpectedFSID", seuil: 200,
              titre: "OneDrive tourne en boucle sur ses fichiers",
              explication: "Sa base de suivi est abîmée. La réparation le redémarre ; si la panne revient, faites une remise à zéro.",
              remede: .remiseAZero),
        Panne(signe: "HandleInitingCoAuthLockedFile", seuil: 1,
              titre: "Fichiers verrouillés par la co-édition Office (en lecture seule)",
              explication: "Fermez Word, Excel et PowerPoint. La réparation redémarre OneDrive.",
              remede: .redemarrer),
        Panne(signe: "failed_to_create_folder", seuil: 1,
              titre: "OneDrive n'arrive pas à créer le dossier d'une bibliothèque",
              explication: "Souvent un reste d'ancienne synchronisation, supprimé par la réparation. Si ça persiste, faites une remise à zéro.",
              remede: .remiseAZero),
    ]

    /// Occurrences de chaque signe connu dans les journaux donnés.
    static func compter(dans journaux: [Data]) -> [String: Int] {
        var total: [String: Int] = [:]
        for p in connues {
            let needle = Data(p.signe.utf8)
            total[p.signe] = journaux.reduce(0) { n, data in
                var count = 0
                var start = data.startIndex
                while let r = data.range(of: needle, in: start..<data.endIndex) { count += 1; start = r.upperBound }
                return n + count
            }
        }
        return total
    }

    /// Les 3 journaux OneDrive les plus récents.
    static func journauxRecents() -> [Data] {
        let files = children(Paths.logs).filter { $0.hasPrefix("SyncEngine-") && $0.hasSuffix(".odl") }
            .map { Paths.logs + "/" + $0 }
        func date(_ f: String) -> Date {
            (try? FileManager.default.attributesOfItem(atPath: f)[.modificationDate] as? Date) ?? .distantPast
        }
        return files.sorted { date($0) > date($1) }.prefix(3).compactMap { FileManager.default.contents(atPath: $0) }
    }
}
