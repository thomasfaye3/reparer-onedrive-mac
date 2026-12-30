import Foundation

/// Vérifie la logique sans ouvrir l'interface : ReparerOneDrive --selftest
enum SelfTest {
    static var failures = 0

    static func expect(_ ok: Bool, _ what: String) {
        print(ok ? "  ok    \(what)" : "  ÉCHEC \(what)")
        if !ok { failures += 1 }
    }

    static func run() -> Bool {
        print("Règles des noms")
        let p = "sites/Maisondelexemple/Espace commun"
        func c(_ n: String, dir: Bool = false, rel: String = "") -> (reasons: [String], proposal: String) {
            NameRules.check(n, relDir: rel, isDir: dir, prefix: p)
        }
        var r = c("Facture: mars?.pdf")
        expect(r.reasons == ["caractère interdit / ?"] && r.proposal == "Facture - mars.pdf", "« Facture/ mars?.pdf » → « Facture - mars.pdf »")
        r = c("notes..")
        expect(r.reasons == ["point à la fin"] && r.proposal == "notes", "point final retiré")
        r = c("Projet <2026>", dir: true)
        expect(r.proposal == "Projet 2026", "« Projet <2026> » → « Projet 2026 »")
        r = c("CON.txt")
        expect(r.proposal == "CON_.txt", "nom réservé CON")
        r = c(" rapport.docx")
        expect(r.reasons == ["espace au début ou à la fin"] && r.proposal == "rapport.docx", "espace en tête")
        r = c("Budget 2026 – Région.xlsx")
        expect(r.reasons.isEmpty, "nom correct accepté")
        let deep = String(repeating: "Un dossier au nom long/", count: 15)
        r = c("Compte rendu du comité de pilotage 2026.docx", rel: String(deep.dropLast()))
        let total = NameRules.length(p) + 1 + NameRules.length(String(deep)) + NameRules.length(r.proposal)
        expect(r.reasons.first?.hasPrefix("chemin trop long") == true && r.proposal.hasSuffix(".docx") && total <= NameRules.limit,
               "chemin trop long : nom raccourci sous 400 caractères (\(r.proposal))")
        var issue = NameIssue(library: "x", path: "/x", relative: "a/b", isDir: false, prefix: p, reasons: ["x"], proposal: "ok.pdf")
        expect(issue.proposalIsValid, "nom proposé valide")
        issue.proposal = "pas bon?.pdf"
        expect(!issue.proposalIsValid, "nom modifié encore refusé détecté")

        print("Configuration OneDrive")
        let line = "libraryScope = 1 11111111111111111111111111111111+1 5 \"Maison de l exemple\" \"Espace commun\" 4 \"https://maisondelexemple.sharepoint.com/sites/Maisondelexemple\" \"22222222-2222-2222-2222-222222222222\" 0123456789abcdef0123456789abcdef 44444444444444444444444444444444 55555555555555555555555555555555 0 \"$Group.Container$/Maison de l exemple.noindex/Maison de l exemple/Maison de l exemple - Espace commun\" 1"
        let lib = Library.parse(iniLine: line)
        expect(lib?.kind == .shared && lib?.list == "Espace commun" && lib?.site == "Maison de l exemple", "bibliothèque et site lus")
        expect(lib?.siteId == "0123456789abcdef0123456789abcdef" && lib?.listId == "55555555555555555555555555555555", "identifiants lus")
        expect(lib?.localPath.hasSuffix("Maison de l exemple - Espace commun") == true, "chemin local lu")
        expect(lib?.onlinePrefix == "sites/Maisondelexemple/Espace commun", "chemin en ligne")
        expect(lib.flatMap { Library(tsv: $0.tsv) } == lib, "enregistrement et relecture")
        let url = lib?.syncURL(email: "a@b.fr")?.absoluteString ?? ""
        expect(url.hasPrefix("odopen://sync/?siteId=%7B01234567-89ab-cdef-0123-456789abcdef%7D") && url.contains("listTitle=Espace%20commun"),
               "lien de resynchronisation")

        print("État en temps réel")
        expect(FileProviderState.obfuscate("Maison de l exemple") == "M{17}e"
               && FileProviderState.obfuscate("OneDrive - Maison de l exemple") == "O{28}e", "noms masqués comme macOS (accents)")
        let dump = """
        header
        -----
        domain: M{17}e (B{43}e)
        -----
              i:.trash fetch-children-metadata: error:'x'
              i:docID(12) create-item: 🔶 error:'NSError'
              i:docID(13) modify-item: 🔶
        -----
        domain: O{28}e (M{17}e)
        -----
              errors: 0
        """
        expect(FileProviderState.jobs(of: "O{28}e", in: dump + "\ndomain: O{28}e (Z{3}e)\n") == nil, "deux emplacements au même nom masqué : état inconnu")
        let a = FileProviderState.state(of: "M{17}e", in: dump)
        expect(a?.jobs == 2 && a?.errors == 1, "opérations et erreurs comptées (corbeille ignorée)")
        let b = FileProviderState.state(of: "O{28}e", in: dump)
        expect(b?.jobs == 0 && b?.errors == 0, "emplacement à jour")

        let jobs = FileProviderState.jobs(of: "M{17}e", in: dump) ?? []
        expect(jobs.map(\.type) == ["create-item", "modify-item"] && !jobs.contains { FileProviderState.isDownload($0.type) },
               "types d'opérations lus (envois)")
        expect(FileProviderState.isDownload("fetch-contents"), "téléchargement reconnu")

        print("Suivi en direct")
        let w = [SyncMonitor.Watched(dir: "/x/Partage", root: "/x", library: "Espace commun")]
        expect(SyncMonitor.folder(for: "/x/Partage/Dossiers/2026/a.pdf", isFile: true, in: w)! == ("Espace commun", "Dossiers/2026"),
               "fichier rattaché à sa bibliothèque et son dossier")
        expect(SyncMonitor.folder(for: "/x/Partage/.DS_Store", isFile: true, in: w) == nil, "fichiers système ignorés")
        expect(SyncMonitor.folder(for: "/ailleurs/a.pdf", isFile: true, in: w) == nil, "hors bibliothèque ignoré")
        let t = Date()
        let busyLoc = [SyncMonitor.Location(id: "a", name: "a", uploads: 0, downloads: 3, errors: 0, known: true)]
        let calmLoc = [SyncMonitor.Location(id: "a", name: "a", known: true)]
        expect(!SyncMonitor.isCalm(locations: busyLoc, lastEventAt: nil, now: t), "téléchargements en attente : pas calme")
        expect(!SyncMonitor.isCalm(locations: calmLoc, lastEventAt: t.addingTimeInterval(-3), now: t), "changement récent : pas calme")
        expect(SyncMonitor.isCalm(locations: calmLoc, lastEventAt: t.addingTimeInterval(-30), now: t), "rien depuis 30 s : calme")
        expect(SyncMonitor.phase(calm: false, transferring: !false, calmSince: nil, startedAt: t.addingTimeInterval(-60), now: t) == .syncing(long: false),
               "activité depuis 1 min : synchronisation en cours")
        expect(SyncMonitor.phase(calm: false, transferring: !false, calmSince: nil, startedAt: t.addingTimeInterval(-400), now: t) == .syncing(long: true),
               "activité depuis plus de 5 min : l'utilisateur est prévenu, le suivi continue")
        expect(SyncMonitor.phase(calm: true, transferring: !true, calmSince: t.addingTimeInterval(-60), startedAt: t.addingTimeInterval(-400), now: t) == .watching(remaining: 240),
               "calme depuis 1 min : arrêt automatique dans 4 min")
        expect(SyncMonitor.phase(calm: true, transferring: !true, calmSince: t.addingTimeInterval(-301), startedAt: t.addingTimeInterval(-400), now: t) == .done,
               "calme depuis 5 min : suivi terminé, tout est synchronisé")
        let errLoc = [SyncMonitor.Location(id: "a", name: "a", uploads: 2, downloads: 0, errors: 2, known: true)]
        expect(!SyncMonitor.isTransferring(locations: errLoc, lastEventAt: nil, now: t), "uniquement des erreurs : aucun transfert")
        expect(SyncMonitor.phase(calm: false, transferring: false, calmSince: nil, startedAt: t, now: t) == .blocked,
               "erreurs sans transfert : état bloqué, rien ne tourne")
        expect(SyncMonitor.isTransferring(locations: busyLoc, lastEventAt: nil, now: t), "téléchargements : transfert en cours")
        let live = NSTemporaryDirectory() + "reparer-suivi-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: live + "/Dossier A", withIntermediateDirectories: true)
        let liveJournal = Journal(dir: live + "-journal")
        let monitor = SyncMonitor(journal: liveJournal)
        monitor.start([SyncMonitor.Watched(dir: live, root: live, library: "Test")], introuvables: [])
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        FileManager.default.createFile(atPath: live + "/Dossier A/nouveau.txt", contents: Data("x".utf8))
        for _ in 0..<50 where !monitor.activities.contains(where: { $0.folder == "Dossier A" }) { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        monitor.stop()
        DispatchQueue.concurrentPerform(iterations: 200) { liveJournal.note("ligne d'essai \($0)") }
        expect(((try? String(contentsOf: liveJournal.textURL, encoding: .utf8)) ?? "").components(separatedBy: "ligne d'essai").count == 201, "journal : aucune ligne perdue à plusieurs")
        expect(monitor.activities.contains { $0.folder == "Dossier A" }, "changement détecté en direct dans « Dossier A »")
        let liveText = (try? String(contentsOf: liveJournal.textURL, encoding: .utf8)) ?? ""
        expect(liveText.contains("activité dans [Test] Dossier A") && liveText.contains("SUIVI DE SYNCHRONISATION arrêté"),
               "activité et résumé notés dans le journal")
        try? FileManager.default.removeItem(atPath: live)
        try? FileManager.default.removeItem(atPath: live + "-journal")

        print("Journal et annulation")
        let tmp = NSTemporaryDirectory() + "reparer-selftest-\(UUID().uuidString)"
        let lib1 = tmp + "/Bibliothèque"
        try? FileManager.default.createDirectory(atPath: lib1 + "/Dossier", withIntermediateDirectories: true)
        let bad = lib1 + "/Dossier/Facture: mars?.pdf"
        FileManager.default.createFile(atPath: bad, contents: Data("test".utf8))
        FileManager.default.createFile(atPath: lib1 + "/CON.txt", contents: Data())
        let journal = Journal(dir: tmp + "/journal")
        let found = NameRules.scan(root: lib1, prefix: p, library: "Test")
        expect(found.count == 2, "2 noms refusés trouvés")
        let renamed = Actions.rename(found.filter { $0.relative.hasPrefix("Dossier") }, journal: journal)
        expect(exists(lib1 + "/Dossier/Facture - mars.pdf") && !exists(bad), "renommé (\(renamed.first ?? ""))")
        let aside = tmp + "/écart"
        _ = Actions.setAside(found.filter { $0.relative == "CON.txt" }, to: aside, journal: journal)
        expect(exists(aside + "/Test/CON.txt") && !exists(lib1 + "/CON.txt"), "mis à l'écart")
        let undoable = journal.undoable()
        expect(undoable.count == 2, "2 actions annulables dans le journal")
        let text = (try? String(contentsOf: journal.textURL, encoding: .utf8)) ?? ""
        expect(text.contains("ancien : ") && text.contains("Facture/ mars?.pdf"), "journal lisible avec l'ancien nom")
        _ = Actions.undo(undoable, journal: journal)
        expect(exists(bad) && exists(lib1 + "/CON.txt"), "annulation : tout est revenu à sa place")
        expect(journal.undoable().isEmpty, "plus rien à annuler")
        try? FileManager.default.removeItem(atPath: tmp)

        print("Dossier de mise à l'écart")
        expect(!Actions.isOutsideSync(Paths.cloud + "/OneDrive-Test/x"), "refusé dans OneDrive")
        expect(!Actions.isOutsideSync(Paths.home + "/Library/Mobile Documents/x"), "refusé dans iCloud")
        expect(Actions.isOutsideSync("/Library/Fonts") && avecDelai(0.1, { sleep(1) }) == nil, "dossier ordinaire accepté ; sans réponse à temps : rien n'est conclu")
        print("  info  « \(display(Paths.aside)) » hors synchronisation : \(Actions.isOutsideSync(Paths.aside) ? "oui" : "NON")")

        print("Sauvegarde avant remise à zéro")
        let g: Int64 = 1_000_000_000
        expect(Sauvegarde.besoin(10 * g) == 12 * g, "10 Go à sauvegarder → 12 Go nécessaires (taille + 20 %)")
        expect(!Sauvegarde.tientSurLeMac(10 * g, libre: 21 * g), "21 Go libres : trop juste (12 + 10 gardés pour macOS)")
        expect(Sauvegarde.tientSurLeMac(10 * g, libre: 22 * g), "22 Go libres : sauvegarde sur le Mac")
        expect(Sauvegarde.dossier(dans: Paths.home).hasSuffix(".nosync"), "sur le Mac : dossier ignoré par iCloud")
        expect(!Sauvegarde.dossier(dans: "/Volumes/Disque").hasSuffix(".nosync"), "sur un disque externe : nom simple")
        expect(RemiseAZero.elements().allSatisfy { !$0.hasPrefix(Paths.cloud) }, "remise à zéro : rien dans les emplacements synchronisés")

        expect(RemiseAZero.elements().allSatisfy { !($0.contains("/Library/Containers/") && isSymlink($0)) },
               "remise à zéro : les passerelles vers Mail, Polices, Trousseau… ne sont pas touchées")

        print("Mémoire de pannes")
        let journal1 = Data(("x HandlePlaceholderUnexpectedFSID y " + String(repeating: "HandlePlaceholderUnexpectedFSID ", count: 2)).utf8)
        let journal2 = Data("HandleInitingCoAuthLockedFile".utf8)
        let c = Pannes.compter(dans: [journal1, journal2])
        expect(c["HandlePlaceholderUnexpectedFSID"] == 3 && c["HandleInitingCoAuthLockedFile"] == 1
               && c["failed_to_create_folder"] == 0, "signes comptés dans plusieurs journaux")

        print("Versions de OneDrive et installation")
        expect(!Installation.nouveauMoteur("26.173.0906") && Installation.nouveauMoteur("26.189.0928")
               && Installation.nouveauMoteur("26.213.1101.0009") && Installation.nouveauMoteur("27.001.0105"),
               "nouveau moteur reconnu à partir de la 26.189")
        let services = "\t\"com.microsoft.OneDriveUpdaterDaemon\" => disabled\n\t\"com.microsoft.OneDriveStandaloneUpdaterDaemon\" => enabled\n"
        expect(Installation.estDesactive("com.microsoft.OneDriveUpdaterDaemon", dans: services)
               && !Installation.estDesactive("com.microsoft.OneDriveStandaloneUpdaterDaemon", dans: services)
               && !Installation.estDesactive("com.microsoft.OneDriveStandaloneUpdater", dans: services),
               "blocage des mises à jour lu service par service")
        let sc = Installation.scriptAdmin(pkg: "/tmp/l'app/OneDrive.pkg", empreinte: Installation.empreinteAncienne, bloquer: true)
        expect(sc.contains("'/tmp/l'\\''app/OneDrive.pkg'") && sc.contains("launchctl disable system/com.microsoft.OneDriveUpdaterDaemon")
               && sc.range(of: "grep -qF")!.lowerBound < sc.range(of: "installer -pkg")!.lowerBound
               && sc.range(of: "[ \"$H\" = '\(Installation.empreinteAncienne)' ]")!.lowerBound < sc.range(of: "installer -pkg")!.lowerBound,
               "installation : chemin protégé, signature et empreinte recontrôlées avant d'installer, mises à jour bloquées")

        expect(ReparerOneDrive.run("/bin/sh", ["-n", "-c", sc]).status == 0, "installation : le script administrateur est une commande valide")

        print("Raccourcis")
        let fm = FileManager.default
        func dossier(_ p: String) { try? fm.createDirectory(atPath: p, withIntermediateDirectories: true) }
        func lien(_ p: String, _ cible: String) { try? fm.createSymbolicLink(atPath: p, withDestinationPath: cible) }
        /// Comme macOS : une étiquette sur chaque emplacement synchronisé, aucune sur les archives.
        func rattacher(_ cloud: String) {
            for n in children(cloud) where !Emplacement.nomArchive(n) {
                let v = "com.microsoft.OneDrive.FileProvider/" + n
                _ = setxattr(cloud + "/" + n, Emplacement.etiquette, v, v.utf8.count, 0, 0)
            }
        }
        // faux dossier personnel, nouveau rangement : un emplacement par bibliothèque
        let rh = NSTemporaryDirectory() + "reparer-raccourcis-\(UUID().uuidString)"
        let cs = rh + "/Library/CloudStorage"
        dossier(cs + "/OneDrive-Exemple")
        dossier(cs + "/OneDrive-Exemple–Exemple-Espacecommun/Dossier A")
        dossier(cs + "/OneDrive-Exemple–ProjetsCommuns")
        dossier(rh + "/Exemple")
        rattacher(cs)
        lien(rh + "/OneDrive - Exemple", cs + "/OneDrive-Exemple")
        lien(rh + "/Exemple/Exemple - Espace commun", cs + "/OneDrive-Exemple–Exemple-Espacecommun")
        lien(rh + "/Exemple/Projets Communs - Documents", cs + "/OneDrive-Exemple–ProjetsCommuns")
        let pn = Raccourcis.portes(home: rh)
        expect(pn.count == 3, "nouveau rangement : 3 portes trouvées")
        let vieux = cs + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun/Dossier A"
        expect(Raccourcis.nouvelleCible(vieux + "/x.pdf", portes: pn) == rh + "/Exemple/Exemple - Espace commun/Dossier A/x.pdf",
               "alias de l'ancien rangement → passe par la porte")
        expect(Raccourcis.nouvelleCible(cs + "/OneDrive-Bibliothèquespartagées-Exemple/Projets Communs - Documents", portes: pn)
               == rh + "/Exemple/Projets Communs - Documents", "bibliothèque « Documents » retrouvée")
        expect(Raccourcis.nouvelleCible(cs + "/OneDrive-Exemple (01-02-2026 10:30)/Notes", portes: pn) == rh + "/OneDrive - Exemple/Notes",
               "alias vers une archive datée → emplacement actuel")
        expect(Raccourcis.nouvelleCible(cs + "/OneDrive-Autre/x", portes: pn) == nil, "emplacement inconnu : aucune proposition")
        // retour à l'ancien rangement : ~/Exemple mène à « Bibliothèques partagées »
        let rh2 = rh + "-ancien"
        let cs2 = rh2 + "/Library/CloudStorage"
        dossier(cs2 + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun")
        rattacher(cs2)
        lien(rh2 + "/Exemple", cs2 + "/OneDrive-Bibliothèquespartagées-Exemple")
        let pa = Raccourcis.portes(home: rh2)
        expect(pa.map(\.nom) == ["Exemple - Espace commun", "Exemple"], "ancien rangement : une porte par bibliothèque, plus le dossier de l'organisation")
        expect(Raccourcis.nouvelleCible(cs2 + "/OneDrive-Bibliothèquespartagées-Exemple", portes: pa) == rh2 + "/Exemple",
               "alias vers « Bibliothèques partagées » → dossier de l'organisation")
        expect(Raccourcis.parUnePorte(cs2 + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun", portes: pa)
               == rh2 + "/Exemple/Exemple - Espace commun", "cible choisie à la main : passe par la porte")
        expect(Raccourcis.parUnePorte("/Library/Fonts", portes: pa) == "/Library/Fonts", "cible choisie hors OneDrive : gardée telle quelle")
        expect(Raccourcis.nouvelleCible(cs2 + "/OneDrive-Exemple–Exemple-Espacecommun/Dossier A", portes: pa)
               == rh2 + "/Exemple/Exemple - Espace commun/Dossier A", "alias du nouveau rangement → porte, après un retour en arrière")
        // un vrai alias du Finder : son adresse est lue sans l'ouvrir
        let al = rh + "/Mon alias"
        if let bm = try? URL(fileURLWithPath: cs + "/OneDrive-Exemple").bookmarkData(options: .suitableForBookmarkFile) {
            try? URL.writeBookmarkData(bm, to: URL(fileURLWithPath: al))
        }
        let lu = Raccourcis.cibleEnregistree(al)
        expect(lu?.genre == .alias && lu?.cible.hasSuffix("/Library/CloudStorage/OneDrive-Exemple") == true, "alias du Finder : adresse enregistrée lue")
        // réparation d'un lien cassé, puis annulation
        dossier(rh + "/Desktop")
        let mort = rh + "/Desktop/Dossier A"
        lien(mort, vieux)
        let it = Raccourcis.classer(genre: .lien, chemin: mort, cible: vieux, portes: pn)
        expect(it.etat == .casse && it.nouvelle == rh + "/Exemple/Exemple - Espace commun/Dossier A" && it.selected,
               "lien cassé reconnu, nouvelle cible vérifiée")
        let jr = Journal(dir: rh + "/journal")
        _ = Raccourcis.reparer([it], journal: jr, rangement: rh + "/de côté")
        let refait = (try? fm.destinationOfSymbolicLink(atPath: mort)) ?? ""
        expect(exists(mort) && Raccourcis.classer(genre: .lien, chemin: mort, cible: refait, portes: pn).etat == .ok,
               "raccourci refait : il s'ouvre et passe par la porte")
        let annulables = jr.undoable()
        expect(annulables.count == 1, "réparation notée dans l'historique")
        _ = Actions.undo(annulables, journal: jr)
        expect((try? fm.destinationOfSymbolicLink(atPath: mort)) == vieux, "annulation : l'ancien raccourci est revenu")
        // recherche : OneDrive n'a pas recréé ses liens, les dossiers réels suffisent
        let lieux = Recherche.emplacements(cloud: cs)
        let rs = Recherche(portes: [], emplacements: lieux)
        let reel = cs + "/OneDrive-Exemple–Exemple-Espacecommun"
        expect(lieux.count == 3 && rs.trouver(vieux).map { $0.chemin == reel + "/Dossier A" && !$0.parNom } == true,
               "sans lien OneDrive : retrouvé dans l'emplacement réel")
        expect(rs.trouver(cs + "/OneDrive-Bibliothèquespartagées-Exemple/Projets Communs - Documents")?.chemin == cs + "/OneDrive-Exemple–ProjetsCommuns",
               "bibliothèque retrouvée malgré son nom écrit autrement")
        // alias vers la bibliothèque entière et vers des sous-dossiers, aucun lien dans le dossier personnel
        let partage = cs + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun"
        expect(rs.trouver(partage)?.chemin == reel, "alias vers la bibliothèque entière : retrouvée")
        dossier(reel + "/Dossier-Un/SOUS - DOSSIER/MODÈLES VALIDÉS")
        expect(rs.trouver(partage + "/Dossier-Un/SOUS - DOSSIER/MODÈLES VALIDÉS").map { $0.chemin.hasPrefix(reel) && !$0.parNom } == true,
               "alias vers un sous-dossier avec accents et tirets : retrouvé")
        // autres formes du même emplacement
        for (forme, attendu) in [("OneDrive-Exemple-Espacecommun", ""), ("OneDrive-Exemple", "/Espace commun"), ("OneDrive-Exemple", "/Exemple - Espace commun")] {
            let c3 = rh + "/forme-\(UUID().uuidString)/Library/CloudStorage"
            dossier(c3 + "/" + forme + attendu + "/Équipe")
            rattacher(c3)
            let r3 = Recherche(portes: [], emplacements: Recherche.emplacements(cloud: c3))
            expect(r3.trouver(partage)?.chemin == c3 + "/" + forme + attendu && r3.trouver(partage + "/Équipe").map { $0.parNom == !attendu.isEmpty } == true,
                   "bibliothèque retrouvée sous la forme « \(forme)\(attendu) »")
        }
        // dossier déplacé, dossier en double, dossier disparu
        dossier(reel + "/Archives/2026/Budget")
        dossier(reel + "/Archives/A/Factures"); dossier(reel + "/Archives/B/Factures")
        let rp = Recherche(portes: pn, emplacements: lieux)
        let base = cs + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun/"
        expect(rp.trouver(base + "Finances/Budget").map { $0.chemin == rh + "/Exemple/Exemple - Espace commun/Archives/2026/Budget" && $0.parNom } == true,
               "dossier déplacé : retrouvé par son nom, par la porte, à vérifier")
        dossier(cs + "/OneDrive-Exemple–ProjetsCommuns/Compta/Devis")
        expect(rp.trouver(base + "Compta/Devis")?.parNom == true, "même chemin dans une autre bibliothèque : à vérifier, pas coché")
        expect(rp.trouver(base + "Finances/Factures") == nil, "deux dossiers du même nom : aucun choix au hasard")
        expect(rp.trouver(base + "Ancien/B/Factures")?.chemin.hasSuffix("/Archives/B/Factures") == true, "même nom : le dossier parent départage")
        expect(rp.trouver(rh + "/Exemple/Exemple - Espace commun/Vieux/Budget")?.chemin.hasSuffix("/2026/Budget") == true,
               "lien passant déjà par une porte mais cassé : cherché aussi")
        var perdu = Raccourcis.Item(genre: .lien, chemin: rh + "/x", cible: cs + "/OneDrive-Bibliothèquespartagées-Exemple/Autre site - Documents/y", etat: .casse)
        rp.completer(&perdu)
        expect(perdu.nouvelle == nil && perdu.raison?.contains("n'est pas synchronisée") == true, "bibliothèque absente : la raison est dite")
        // vécu le 15/12/2026 : anciens alias + archive + vrai dossier. L'archive a été choisie à tort.
        let h4 = rh + "/cas-archive", c4 = h4 + "/Library/CloudStorage"
        let vrai = c4 + "/OneDrive-Exemple–Exemple-Espacecommun"
        let ancien = c4 + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun"
        let archive = c4 + "/OneDrive-Bibliothèquespartagées-Exemple (09-12-2026 18:47)"
        let dansArchive = archive + "/Exemple - Espace commun"
        for d in [vrai, dansArchive] { dossier(d + "/Communication/GUIDE D'ACCÈS") }
        dossier(dansArchive + "/Vieux dossier"); dossier(c4 + "/OneDrive-Exemple"); dossier(h4 + "/Desktop")
        rattacher(c4)
        expect(Emplacement.vivant(vrai) == true && Emplacement.vivant(archive) == false, "vrai dossier et archive distingués par l'étiquette de macOS")
        let sansDate = c4 + "/OneDrive-Ancien"
        dossier(sansDate)
        expect(Emplacement.vivant(sansDate) == false, "archive sans date dans son nom : reconnue aussi")
        lien(h4 + "/Exemple", archive)   // lien du dossier personnel resté vers l'archive
        let p4 = Raccourcis.portes(home: h4)
        expect(p4.isEmpty, "un lien vers une archive n'est pas une porte")
        let r4 = Recherche(portes: p4, emplacements: Recherche.emplacements(cloud: c4))
        for (reste, quoi) in [("", "bibliothèque entière"), ("/Communication/GUIDE D'ACCÈS", "sous-dossier avec accents et apostrophe")] {
            var i = Raccourcis.classer(genre: .lien, chemin: h4 + "/Desktop/a", cible: ancien + reste, portes: p4)
            r4.completer(&i)
            expect(i.etat == .casse && i.nouvelle == vrai + reste && i.selected, "ancien alias, \(quoi) : le vrai dossier est choisi, pas l'archive")
            var j = Raccourcis.classer(genre: .lien, chemin: h4 + "/Desktop/b", cible: dansArchive + reste, portes: p4)
            r4.completer(&j)
            expect(j.etat == .archive && j.nouvelle == vrai + reste && j.selected, "raccourci déjà vers l'archive, \(quoi) : détecté et corrigé")
        }
        let viaLien = Raccourcis.classer(genre: .lien, chemin: h4 + "/Desktop/c", cible: h4 + "/Exemple/Exemple - Espace commun", portes: p4)
        expect(viaLien.etat == .archive, "raccourci qui atteint l'archive à travers un autre lien : détecté")
        // un vrai alias du Finder, que macOS suit tout seul dans l'archive quand OneDrive la renomme
        dossier(ancien + "/Suivi"); dossier(vrai + "/Suivi")
        let al4 = h4 + "/Desktop/Suivi"
        if let bm = try? URL(fileURLWithPath: ancien + "/Suivi").bookmarkData(options: .suitableForBookmarkFile) {
            try? URL.writeBookmarkData(bm, to: URL(fileURLWithPath: al4))
        }
        let avant4 = Raccourcis.cibleEnregistree(al4)?.cible ?? ""
        try? fm.moveItem(atPath: ancien + "/Suivi", toPath: dansArchive + "/Suivi")
        try? fm.removeItem(atPath: c4 + "/OneDrive-Bibliothèquespartagées-Exemple")
        var suivi = Raccourcis.classer(genre: .alias, chemin: al4, cible: avant4, portes: p4)
        r4.completer(&suivi)
        expect(suivi.nouvelle == vrai + "/Suivi", "alias suivi par macOS dans l'archive : c'est quand même le vrai dossier")
        // archive seule, ou contenu présent seulement dans l'archive
        var seul = Raccourcis.classer(genre: .lien, chemin: h4 + "/Desktop/d", cible: dansArchive + "/Vieux dossier", portes: p4)
        r4.completer(&seul)
        expect(seul.nouvelle == nil && seul.raison?.contains("archive") == true, "présent seulement dans l'archive : aucun remplacement, message clair")
        let c5 = h4 + "/seule/Library/CloudStorage"
        dossier(c5 + "/" + (archive as NSString).lastPathComponent + "/Exemple - Espace commun/Dossier")
        let r5 = Recherche(portes: [], emplacements: Recherche.emplacements(cloud: c5))
        expect(r5.trouver(c5 + "/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun/Dossier") == nil, "archive seule : jamais proposée")
        // réparation vers une archive : refusée, l'original reste
        lien(h4 + "/Desktop/e", ancien)
        var force = Raccourcis.Item(genre: .lien, chemin: h4 + "/Desktop/e", cible: ancien, etat: .casse)
        force.nouvelle = dansArchive
        let refus = Raccourcis.reparer([force], journal: jr, rangement: h4 + "/de côté")
        expect(refus.first?.contains("pas dans un dossier synchronisé") == true && (try? fm.destinationOfSymbolicLink(atPath: h4 + "/Desktop/e")) == ancien, "réparation vers une archive refusée : l'original reste")
        // bibliothèque trouvée malgré l'adresse interne du nouveau moteur
        let bib4 = Library(kind: .shared, list: "Espace commun", site: "Exemple", url: "", siteId: "", webId: "", listId: "",
                           localPath: "$Group.Container$/Exemple.noindex/Autre nom")
        expect(OneDrive.localFolder(bib4, cloud: c4).map { $0.dir == vrai && $0.root == vrai } == true, "nouveau rangement : dossier de la bibliothèque trouvé")
        // étiquettes : toutes les formes de OneDrive, mais pas un autre service
        for (v, attendu) in [("com.microsoft.OneDrive-mac.FileProvider/x", true), ("com.google.drivefs.fpext/x", false)] {
            _ = setxattr(sansDate, Emplacement.etiquette, v, v.utf8.count, 0, 0)
            expect(Emplacement.vivant(sansDate) == attendu, "étiquette « \(v) » : \(attendu ? "OneDrive" : "pas OneDrive")")
        }
        // un vrai fichier a pris la place du raccourci depuis la recherche : on n'y touche pas
        let place = h4 + "/Desktop/place"
        fm.createFile(atPath: place, contents: Data("x".utf8))
        var perime = Raccourcis.Item(genre: .lien, chemin: place, cible: ancien, etat: .casse)
        perime.nouvelle = vrai
        _ = Raccourcis.reparer([perime], journal: jr, rangement: h4 + "/de côté")
        expect(!isSymlink(place) && fm.contents(atPath: place) == Data("x".utf8), "fichier posé à la place du raccourci : jamais déplacé")
        // sauvegarde : une parenthèse dans le nom n'en fait pas une archive
        let c7 = h4 + "/parenthèse/Library/CloudStorage"
        dossier(c7 + "/OneDrive-Exemple–Compta(2026)"); dossier(c7 + "/OneDrive-Exemple (09-12-2026 18:47)")
        expect(Sauvegarde.racines(cloud: c7) == [c7 + "/OneDrive-Exemple–Compta(2026)"], "sauvegarde : bibliothèque avec parenthèses comprise, archive datée laissée")
        // archive de l'espace personnel
        dossier(c7 + "/OneDrive-Exemple"); rattacher(c7)
        fm.createFile(atPath: c7 + "/OneDrive-Exemple (09-12-2026 18:47)/seul.txt", contents: Data("x".utf8))
        let e7 = Archives.comparer(Archives.toutes(cloud: c7), recherche: Recherche(portes: [], emplacements: Recherche.emplacements(cloud: c7)))
        expect(e7.ecarts.map(\.quoi) == ["absent de OneDrive"] && e7.sansVraiDossier.isEmpty, "archive de l'espace personnel : comparée au bon dossier")
        // un dossier illisible : jamais de sauvegarde « complète »
        let ferme = h4 + "/mesure/fermé"
        dossier(ferme)
        chmod(ferme, 0)
        let mf = Sauvegarde.mesurer(racines: [h4 + "/mesure"], progress: { _ in })
        expect(mf.illisibles.count == 1 && !Sauvegarde.copier(mf, vers: h4 + "/copie", progress: { _ in }).isEmpty, "dossier illisible : la sauvegarde est refusée, pas dite complète")
        var refuses = 0
        _ = NameRules.scan(root: h4 + "/mesure", prefix: "", library: "Test", illisible: { _ in refuses += 1 })
        expect(refuses == 1, "dossier illisible : signalé dans le contrôle des noms")
        chmod(ferme, 0o755)
        // la même bibliothèque synchronisée à deux endroits : la plus récente, même si l'autre a des fichiers plus neufs
        let c6 = h4 + "/double/Library/CloudStorage"
        let vieux6 = c6 + "/OneDrive-Bibliothèquespartagées-Exemple", neuf6 = c6 + "/OneDrive-Exemple–Exemple-Espacecommun"
        dossier(vieux6 + "/Exemple - Espace commun/Plans"); dossier(neuf6 + "/Plans")
        rattacher(c6)
        func naissance(_ p: String, _ jours: Double) { try? fm.setAttributes([.creationDate: Date(timeIntervalSinceNow: jours * 86400)], ofItemAtPath: p) }
        naissance(vieux6, -30); naissance(neuf6, -5)
        fm.createFile(atPath: vieux6 + "/Exemple - Espace commun/Plans/neuf.txt", contents: Data())
        let r6 = Recherche(portes: [], emplacements: Recherche.emplacements(cloud: c6))
        expect(r6.trouver(dansArchive + "/Plans").map { $0.chemin == neuf6 + "/Plans" && $0.parNom } == true
               && OneDrive.localFolder(bib4, cloud: c6)?.dir == neuf6, "deux emplacements synchronisés : le plus récent, à vérifier")
        naissance(vieux6, -2)
        expect(OneDrive.localFolder(bib4, cloud: c6)?.root == vieux6, "deux emplacements : c'est la date qui décide, pas le nom")
        // travail resté dans l'archive
        func fichier(_ p: String, _ jours: Double) {
            fm.createFile(atPath: p, contents: Data("x".utf8))
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: jours * 86400)], ofItemAtPath: p)
        }
        fichier(vrai + "/commun.txt", -10); fichier(dansArchive + "/commun.txt", -10)
        fichier(vrai + "/repris.txt", -10); fichier(dansArchive + "/repris.txt", -1)
        fichier(dansArchive + "/Vieux dossier/oublié.txt", -2)
        // modifié des deux côtés : même taille mais touché après la mise de côté, puis taille différente
        let mise = DateFormatter()
        mise.locale = Locale(identifier: "en_US_POSIX")
        mise.dateFormat = "dd-MM-yyyy HH:mm"
        let jourArchive = mise.date(from: "09-12-2026 18:47")!.timeIntervalSinceNow / 86400
        fichier(dansArchive + "/deux.txt", jourArchive + 0.5); fichier(vrai + "/deux.txt", jourArchive + 1)
        fichier(dansArchive + "/taille.txt", jourArchive - 30); fichier(vrai + "/taille.txt", jourArchive + 1)
        fm.createFile(atPath: vrai + "/taille.txt", contents: Data("xyz".utf8))
        let ec = Archives.comparer(Archives.toutes(cloud: c4).filter { $0 == archive }, recherche: r4)
        expect(ec.complet && ec.total == 5 && ec.ecarts.map { ($0.chemin as NSString).lastPathComponent } == ["repris.txt", "oublié.txt", "deux.txt", "taille.txt"]
               && ec.ecarts.map { String($0.quoi.prefix(4)) } == ["plus", "abse", "diff", "diff"], "archive comparée : absents, plus récents et différents signalés, le plus récent d'abord")
        expect(SyncMonitor.nonControles([]).count == 1, "aucun dossier suivi : jamais « Tout est synchronisé »")
        expect(SyncMonitor.nonControles([.init(id: "a", name: "A", known: true), .init(id: "b", name: "B", introuvable: true), .init(id: "c", name: "C")]) == ["B", "C"],
               "bibliothèque introuvable ou état inconnu : jamais « Tout est synchronisé »")
        // comparaison d'une sauvegarde faite dans l'ancien rangement avec OneDrive dans le nouveau
        let sv = rh + "/sauvegarde/OneDrive-Bibliothèquespartagées-Exemple/Exemple - Espace commun/Dossier A"
        dossier(sv)
        for n in ["revenu.pdf", "perdu.pdf"] { fm.createFile(atPath: sv + "/" + n, contents: Data("x".utf8)) }
        fm.createFile(atPath: cs + "/OneDrive-Exemple–Exemple-Espacecommun/Dossier A/revenu.pdf", contents: Data("x".utf8))
        let cmp = Sauvegarde.absents(de: rh + "/sauvegarde", portes: pn, cloud: cs)
        expect(cmp.total == 2 && cmp.absents.count == 1 && cmp.absents.first?.hasSuffix("perdu.pdf") == true,
               "sauvegarde comparée malgré le changement de rangement : 1 fichier absent sur 2")
        try? fm.removeItem(atPath: rh)
        try? fm.removeItem(atPath: rh2)

        print(failures == 0 ? "\nTous les tests sont passés." : "\n\(failures) test(s) en échec.")
        return failures == 0
    }
}
