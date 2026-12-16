import AppKit

/// Mode démonstration : `--demo`. Tous les écrans avec de faux exemples, pour voir l'app sans risque.
/// Aucune action n'est exécutée : chaque bouton qui agirait affiche `Demo.message` à la place.
/// `--captures <dossier>` : même chose, puis enregistre une image de chaque écran et quitte.
enum Demo {
    static let captures: String? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--captures"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()
    static let actif = CommandLine.arguments.contains("--demo") || captures != nil
    static let message = "Mode démonstration : rien n'a été fait, ni OneDrive ni vos fichiers ne sont touchés."

    static var raccourcis: [Raccourcis.Item] {
        let h = Paths.home, cs = h + "/Library/CloudStorage"
        let vieux = cs + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun"
        let porte = h + "/Exemple/Exemple - Espace commun"
        return [
            .init(genre: .alias, chemin: h + "/Desktop/Budget 2027", cible: vieux + "/Finances/Budget 2027",
                  etat: .casse, nouvelle: porte + "/Finances/Budget 2027", selected: true),
            .init(genre: .alias, chemin: h + "/Desktop/Espace commun", cible: vieux,
                  etat: .casse, nouvelle: porte, selected: true),
            .init(genre: .favori, chemin: "Dossiers en cours", cible: "",
                  etat: .casse, nouvelle: porte + "/Dossiers en cours", selected: true),
            .init(genre: .lien, chemin: h + "/Documents/Mes notes", cible: cs + "/OneDrive-Exemple/Notes",
                  etat: .fragile, nouvelle: h + "/OneDrive - Exemple/Notes", selected: true),
            .init(genre: .alias, chemin: h + "/Desktop/Ancien projet", cible: cs + "/OneDrive-Autre/Projet", etat: .casse),
            .init(genre: .lien, chemin: h + "/Desktop/Photos équipe", cible: porte + "/Photos", etat: .ok),
        ]
    }

    static var rapport: Report {
        var r = Report()
        func section(_ titre: String, _ lignes: [(RowState, String, String)]) {
            r.sections.append(ReportSection(title: titre, rows: lignes.map { Row(state: $0.0, title: $0.1, detail: $0.2) }))
        }
        section("OneDrive", [
            (.ok, "Version 26.213.1101", "Nouveau moteur de synchronisation · nouveau rangement (un dossier par bibliothèque) · mises à jour actives"),
            (.ok, "OneDrive est lancé", ""),
            (.ok, "Connecté", "prenom.nom@exemple.fr"),
            (.ok, "Aucun reste d'ancienne synchronisation", ""),
        ])
        section("OneDrive du compte", [(.ok, "En ligne : le site répond", ""), (.ok, "Dossier local accessible", "OneDrive-Exemple")])
        section("SharePoint « Exemple - Espace commun »", [
            (.ok, "En ligne : le site répond", ""),
            (.problem, "N'est plus synchronisé sur ce Mac", "La réparation le resynchronise."),
        ])
        section("Synchronisation en temps réel", [(.working, "OneDrive (espace personnel)", "12 opération(s) en cours (envoi ou téléchargement). Patientez puis vérifiez à nouveau.")])
        section("Noms de fichiers et dossiers", [(.problem, "2 élément(s) au nom refusé par OneDrive", "Ils ne se synchronisent pas. Ouvrez « Noms refusés » pour les renommer ou les mettre à l'écart.")])
        section("Santé de la synchronisation", [(.ok, "Pas de blocage signalé", ""), (.ok, "Place libre sur le Mac : 182 Go", "")])
        section("Raccourcis vers OneDrive", [
            (.problem, "4 raccourci(s) cassé(s)", "Alias, liens ou favoris du Finder qui ne mènent plus nulle part. Ouvrez « Raccourcis » pour voir la liste et les refaire."),
            (.info, "1 raccourci(s) fragile(s)", "Ils marchent, mais casseront au prochain changement de rangement de OneDrive. « Raccourcis » peut les consolider."),
        ])
        r.repairs.restart = true
        r.email = "prenom.nom@exemple.fr"
        r.raccourcis = raccourcis
        r.issues = [
            NameIssue(library: "Espace commun", path: "/exemple", relative: "Factures/Facture: mars?.pdf", isDir: false,
                      prefix: "sites/Exemple/Espace commun", reasons: ["caractère interdit / ?"], proposal: "Facture - mars.pdf"),
            NameIssue(library: "Espace commun", path: "/exemple", relative: "Projet <2027>", isDir: true,
                      prefix: "sites/Exemple/Espace commun", reasons: ["caractère interdit < >"], proposal: "Projet 2027"),
        ]
        return r
    }

    static var plan: AppModel.PlanRemise {
        var p = AppModel.PlanRemise()
        p.mesure.fichiers = Array(repeating: (chemin: "", octets: 0), count: 1284)
        p.mesure.octets = 3_200_000_000
        p.mesure.enLigne = Array(repeating: (chemin: "", octets: 0), count: 8730)
        p.libreMac = 182_000_000_000
        p.destination = Paths.home
        return p
    }

    /// Une image par écran, dans `dir`. Sert à refaire les captures du README : `--captures docs/captures`.
    static func capturer(_ model: AppModel, vers dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let ecrans: [(String, () -> Void)] = [
            ("1-accueil", { model.screen = .home }),
            ("2-bilan", { model.screen = .report }),
            ("3-raccourcis", { model.screen = .shortcuts }),
            ("4-noms-refuses", { model.screen = .names }),
            ("5-remise-a-zero", { model.choix = .ancienne; model.screen = .reset }),
        ]
        model.report = rapport
        model.issues = rapport.issues
        model.raccourcis = raccourcis
        model.plan = plan
        for (i, e) in ecrans.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 1.5) {
                e.1()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    // vraie photo de la fenêtre (un rendu hors écran perd le fond translucide et le texte des boutons)
                    if let w = NSApp.windows.first(where: { $0.isVisible }) {
                        run("/usr/sbin/screencapture", ["-x", "-o", "-l", "\(w.windowNumber)", dir + "/" + e.0 + ".png"])
                    }
                    if i == ecrans.count - 1 { exit(0) }
                }
            }
        }
    }
}
