import AppKit

final class AppModel: ObservableObject {
    enum Screen { case home, working, report, names, history, sync, reset, shortcuts }
    @Published var raccourcis: [Raccourcis.Item] = []
    @Published var choix: Installation.Choix = .garder   // version de OneDrive à remettre après la remise à zéro

    /// Ce qu'il faut sauvegarder avant une remise à zéro, et où.
    struct PlanRemise {
        var mesure = Sauvegarde.Mesure()
        var libreMac: Int64 = 0
        var destination: String?   // dossier parent choisi (Mac, disque externe ou lecteur réseau)
        var besoin: Int64 { Sauvegarde.besoin(mesure.octets) }
    }
    @Published var plan = PlanRemise()

    @Published var screen: Screen = .home
    @Published var step = ""
    @Published var report = Report()
    @Published var issues: [NameIssue] = []
    @Published var history: [JournalEntry] = []
    @Published var undoSelection: Set<UUID> = []
    @Published var messages: [String] = []

    let journal = Journal(dir: Paths.support)
    lazy var monitor = SyncMonitor(journal: journal)

    /// Écran de suivi en direct, sans rien forcer.
    func openSync() {
        Diag.info("action", "bouton Suivre la synchronisation")
        if Demo.actif { screen = .sync; return }   // écran vide : aucune vraie bibliothèque n'est lue
        monitor.clearLog()
        monitor.effacerResultat()
        screen = .sync
        DispatchQueue.global(qos: .userInitiated).async {   // un OneDrive en difficulté peut tarder à répondre
            let libs = SyncMonitor.libraries(), absentes = SyncMonitor.introuvables()
            DispatchQueue.main.async { if self.screen == .sync && !self.monitor.busy { self.monitor.start(libs, introuvables: absentes) } }
        }
    }

    /// Redémarre OneDrive et lui fait relire chaque bibliothèque, puis suit la synchronisation en direct.
    /// En démonstration, aucune action réelle : on le dit et on s'arrête.
    private func demo() -> Bool {
        guard Demo.actif else { return false }
        messages = [Demo.message]
        return true
    }

    func forceSync() {
        if demo() { return }
        Diag.info("action", "bouton Forcer la synchronisation")
        screen = .sync
        monitor.forceSync()
    }

    func leaveSync() {
        monitor.stop()
        screen = report.sections.isEmpty ? .home : .report
    }

    /// Une action qui modifie le Mac est en cours : on ne quitte pas au milieu (voir `Fermeture`).
    private(set) var modificationEnCours = false
    var occupe: Bool { modificationEnCours || monitor.busy }

    private func background(modifie: Bool = false, _ work: @escaping () -> Void) {
        screen = .working
        if modifie { modificationEnCours = true }
        DispatchQueue.global(qos: .userInitiated).async {
            work()
            if modifie { DispatchQueue.main.async { self.modificationEnCours = false } }
        }
    }

    private func setStep(_ s: String) { DispatchQueue.main.async { self.step = s } }

    func verify(keepMessages: Bool = false) {
        Diag.info("action", keepMessages ? "nouvelle vérification après une action" : "bouton Vérifier")
        if !keepMessages { messages = [] }
        if Demo.actif {   // faux bilan, rien n'est lu sur ce Mac
            report = Demo.rapport; issues = report.issues; raccourcis = report.raccourcis; screen = .report
            return
        }
        step = "Vérification…"
        background {
            let r = Checker(progress: self.setStep).run()
            DispatchQueue.main.async {
                self.report = r
                self.issues = r.issues
                self.raccourcis = r.raccourcis
                self.screen = .report
            }
        }
    }

    func repair() {
        if demo() { return }
        Diag.info("action", "bouton Réparer")
        let r = report
        background(modifie: true) {
            Checker.repair(r.repairs, email: r.email, progress: self.setStep)
            DispatchQueue.main.async {
                self.messages = ["Réparation terminée. Nouvelle vérification ci-dessous."]
                self.verify(keepMessages: true)
            }
        }
    }

    var selectedIssues: [NameIssue] { issues.filter(\.selected) }

    func renameSelected() {
        if demo() { return }
        let items = selectedIssues
        Diag.info("action", "bouton Renommer : \(items.count) élément(s) — " + items.map { "\($0.display) → \($0.proposal)" }.joined(separator: " | "))
        step = "Renommage…"
        background(modifie: true) {
            let out = Actions.rename(items, journal: self.journal)
            self.restartAndVerify(out)
        }
    }

    func setAsideSelected() {
        if demo() { return }
        Diag.info("action", "bouton Mettre à l'écart : \(selectedIssues.map(\.display))")
        guard Actions.isOutsideSync(Paths.aside) else {
            messages = ["Mise à l'écart refusée : le dossier « \(display(Paths.aside)) » est dans une zone synchronisée."]
            return
        }
        let items = selectedIssues
        step = "Mise à l'écart…"
        background(modifie: true) {
            let out = Actions.setAside(items, to: Paths.aside, journal: self.journal)
            self.restartAndVerify(out)
        }
    }

    private func restartAndVerify(_ out: [String]) {
        setStep("Redémarrage de OneDrive pour synchroniser le reste…")
        OneDrive.restart()
        DispatchQueue.main.async {
            self.messages = out
            self.verify(keepMessages: true)
        }
    }

    func openHistory() {
        history = journal.undoable()
        undoSelection = []
        screen = .history
    }

    func undoSelected() {
        if demo() { return }
        let items = history.filter { undoSelection.contains($0.id) }
        Diag.info("action", "bouton Annuler : \(items.map(\.id))")
        step = "Annulation…"
        background(modifie: true) {
            let out = Actions.undo(items, journal: self.journal)
            DispatchQueue.main.async {
                self.messages = out
                self.openHistory()
            }
        }
    }

    // MARK: Raccourcis (alias, liens, favoris du Finder)

    var raccourcisATraiter: [Raccourcis.Item] { raccourcis.filter { $0.etat != .ok } }

    func openShortcuts() {
        Diag.info("action", "bouton Raccourcis")
        messages = []
        if Demo.actif { raccourcis = Demo.raccourcis; screen = .shortcuts; return }
        step = "Recherche des raccourcis vers OneDrive…"
        background {
            let r = Raccourcis.inventaire(progress: self.setStep)
            DispatchQueue.main.async { self.raccourcis = r; self.screen = .shortcuts }
        }
    }

    /// Coche ou décoche tous les raccourcis qui ont une nouvelle adresse.
    func selectAllShortcuts(_ oui: Bool) {
        for i in raccourcis.indices where raccourcis[i].nouvelle != nil {
            raccourcis[i].selected = oui && raccourcis[i].etat != .illisible   // sans réponse de macOS : seulement un par un
        }
    }

    /// Raccourci cassé dont l'app n'a pas retrouvé la cible : l'utilisateur montre le dossier ou le fichier.
    func chooseTarget(_ item: Raccourcis.Item) {
        if demo() { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: Paths.home)
        panel.prompt = "Choisir"
        panel.message = "Où doit mener « \(item.nom) » ? Choisissez le dossier ou le fichier dans OneDrive."
        guard panel.runModal() == .OK, let choisi = panel.url?.path else { return }
        guard choisi != item.chemin, !choisi.hasPrefix(item.chemin + "/") else {
            messages = ["Ce raccourci ne peut pas mener à lui-même : choisissez le vrai dossier ou fichier."]
            return
        }
        messages = []
        DispatchQueue.global(qos: .userInitiated).async {   // lire les portes peut attendre OneDrive
            let cible = Raccourcis.parUnePorte(choisi, portes: Raccourcis.portes())
            guard Emplacement.mene(cible) else {
                DispatchQueue.main.async { self.messages = ["Ce dossier n'est pas synchronisé par OneDrive (archive ou dossier local) : choisissez-en un autre."] }
                return
            }
            Diag.info("action", "cible choisie à la main pour \(display(item.chemin)) : \(display(cible))")
            DispatchQueue.main.async {
                guard let i = self.raccourcis.firstIndex(where: { $0.id == item.id }) else { return }
                self.raccourcis[i].nouvelle = cible
                self.raccourcis[i].parNom = false
                self.raccourcis[i].selected = true
            }
        }
    }

    func repairShortcuts() {
        if demo() { return }
        let items = raccourcis.filter { $0.selected && $0.nouvelle != nil }
        Diag.info("action", "bouton Refaire les raccourcis : \(items.map(\.chemin))")
        step = "Réparation des raccourcis…"
        background(modifie: true) {
            let out = Raccourcis.reparer(items, journal: self.journal)
            let r = Raccourcis.inventaire(progress: self.setStep)
            DispatchQueue.main.async { self.messages = out; self.raccourcis = r; self.screen = .shortcuts }
        }
    }

    // MARK: Liste des bibliothèques (pour un Mac qui ne les a jamais synchronisées)

    func exportLibraries() {
        if demo() { return }
        guard exists(Paths.savedLibraries) else {
            messages = ["Aucune bibliothèque retenue sur ce Mac : lancez d'abord « Vérifier » quand tout va bien."]
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "bibliotheques-onedrive.tsv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(contentsOf: URL(fileURLWithPath: Paths.savedLibraries)).write(to: url)
            messages = ["Liste des bibliothèques exportée : \(display(url.path))"]
        } catch { messages = ["Export impossible : \(Diag.describe(error))"] }
    }

    func importLibraries() {
        if demo() { return }
        let panel = NSOpenPanel()
        panel.message = "Choisissez la liste exportée depuis un Mac où les bibliothèques sont synchronisées."
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        // fichier venu d'ailleurs : seules de vraies adresses SharePoint et de vrais identifiants passent
        let hex = "^[0-9a-f]{32}$"
        let lues = text.components(separatedBy: .newlines).compactMap { Library(tsv: $0) }.filter { l in
            l.kind == .shared && URL(string: l.url).map { $0.scheme == "https" && ($0.host ?? "").hasSuffix(".sharepoint.com") } == true
                && [l.siteId, l.webId, l.listId].allSatisfy { $0.range(of: hex, options: .regularExpression) != nil }
        }
        guard !lues.isEmpty else { messages = ["Ce fichier ne contient aucune bibliothèque SharePoint valable."]; return }
        // OneDrive synchronisera ce que désigne ce fichier : on montre les sites et on demande avant
        let sites = Set(lues.compactMap { URL(string: $0.url)?.host }).sorted()
        let alerte = NSAlert()
        alerte.messageText = "Importer \(lues.count) bibliothèque(s) ?"
        alerte.informativeText = "Elles viennent de : \(sites.joined(separator: ", ")).\nN'importez que si c'est bien le SharePoint de cette organisation."
        alerte.addButton(withTitle: "Importer")
        alerte.addButton(withTitle: "Annuler")
        guard alerte.runModal() == .alertFirstButtonReturn else { return }
        var libs = OneDrive.savedLibraries()
        for var l in lues where !libs.contains(where: { $0.listId == l.listId }) {
            l.localPath = "\(l.site) - \(l.list)"   // jamais le chemin écrit dans le fichier
            libs.append(l)
        }
        OneDrive.saveLibraries(libs, email: OneDrive.email() ?? "")
        Diag.info("action", "import de \(lues.count) bibliothèque(s) : \(lues.map(\.title))")
        messages = ["\(lues.count) bibliothèque(s) importée(s). Cliquez sur « Vérifier » puis « Réparer » : elles se synchronisent sans passer par le site SharePoint."]
    }

    // MARK: Remise à zéro

    /// Mesure ce qu'il faut sauvegarder et regarde si le Mac a la place.
    func openReset() {
        Diag.info("action", "bouton Remise à zéro")
        messages = []
        if Demo.actif { plan = Demo.plan; screen = .reset; return }
        step = "Mesure de ce qu'il faut sauvegarder…"
        background {
            var p = PlanRemise()
            p.mesure = Sauvegarde.mesurer(progress: self.setStep)
            p.libreMac = Sauvegarde.libre(Paths.home) ?? 0
            if Sauvegarde.tientSurLeMac(p.mesure.octets, libre: p.libreMac) { p.destination = Paths.home }
            Diag.info("sauvegarde", "à sauvegarder \(Sauvegarde.go(p.mesure.octets)), besoin \(Sauvegarde.go(p.besoin)), libre sur le Mac \(Sauvegarde.go(p.libreMac)) → "
                      + (p.destination == nil ? "pas assez de place, disque externe ou lecteur réseau demandé" : "sauvegarde sur le Mac"))
            DispatchQueue.main.async { self.plan = p; self.screen = .reset }
        }
    }

    /// Disque externe ou lecteur réseau choisi par l'utilisateur : assez de place, hors synchronisation.
    func chooseDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.message = "Choisissez un disque externe ou un lecteur réseau avec au moins \(Sauvegarde.go(plan.besoin)) libres."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.path
        let libre = Sauvegarde.libre(path) ?? 0
        Diag.info("sauvegarde", "destination proposée : \(display(path)), libre \(Sauvegarde.go(libre)), besoin \(Sauvegarde.go(plan.besoin))")
        if libre < plan.besoin {
            messages = ["Pas assez de place sur « \(url.lastPathComponent) » : \(Sauvegarde.go(libre)) libres, il faut au moins \(Sauvegarde.go(plan.besoin))."]
        } else if !Actions.isOutsideSync(path) {
            messages = ["Ce dossier est synchronisé (OneDrive ou iCloud) : choisissez un disque externe ou un lecteur réseau."]
        } else if !FileManager.default.isWritableFile(atPath: path) {
            messages = ["Impossible d'écrire sur « \(url.lastPathComponent) ». Vérifiez le disque ou les droits du lecteur réseau."]
        } else {
            messages = []
            plan.destination = path
        }
    }

    /// Sauvegarde (copie vérifiée), puis remise à zéro seulement si aucun fichier n'a échoué.
    func runReset() {
        if demo() { return }
        guard let parent = plan.destination else { return }
        let p = plan, choix = self.choix
        Diag.info("action", "remise à zéro confirmée, sauvegarde vers \(display(parent)), version ensuite : \(choix.rawValue)")
        background(modifie: true) {
            // L'installateur d'abord : s'il manque ou n'est pas signé Microsoft, rien n'est effacé.
            var pkg: (pkg: String, empreinte: String)?
            if choix != .garder {
                pkg = Installation.preparer(choix, progress: self.setStep)
                guard pkg != nil else {
                    DispatchQueue.main.async {
                        self.messages = ["Installateur de OneDrive introuvable, ou signature Microsoft non reconnue : remise à zéro ANNULÉE, rien n'a été touché."]
                        self.screen = .reset
                    }
                    return
                }
            }
            // Les bibliothèques de ce Mac, pour les remettre d'un clic après la reconnexion.
            var libs = OneDrive.savedLibraries()
            for l in OneDrive.syncedLibraries() where l.kind == .shared && !libs.contains(where: { $0.listId == l.listId }) { libs.append(l) }
            guard libs.isEmpty || OneDrive.saveLibraries(libs, email: OneDrive.email() ?? "") else {
                DispatchQueue.main.async {
                    self.messages = ["La liste des bibliothèques n'a pas pu être enregistrée : remise à zéro ANNULÉE, rien n'a été touché."]
                    self.screen = .reset
                }
                return
            }
            let dest = Sauvegarde.dossier(dans: parent)
            self.setStep("Fermeture de OneDrive avant la sauvegarde…")
            OneDrive.quit()
            // des fichiers ont pu arriver depuis l'ouverture de l'écran : on remesure, OneDrive fermé
            let mesure = Sauvegarde.mesurer(progress: self.setStep)
            let libre = Sauvegarde.libre(parent) ?? 0
            let echecs = OneDrive.isRunning ? ["OneDrive ne se ferme pas"]
                : libre < Sauvegarde.besoin(mesure.octets) + (parent == Paths.home ? Sauvegarde.reserveMac : 0) ? ["Plus assez de place pour la sauvegarde"]
                : Sauvegarde.copier(mesure, vers: dest, progress: self.setStep)
            guard echecs.isEmpty else {
                OneDrive.launch()
                DispatchQueue.main.async {
                    self.messages = ["Sauvegarde incomplète (\(echecs.count) échec(s)) : remise à zéro ANNULÉE, rien n'a été effacé. OneDrive est relancé.",
                                     "Premier échec : \(echecs[0]). Détail dans le journal." + (exists(dest) ? " Sauvegarde partielle : \(display(dest))" : "")]
                    self.screen = .reset
                }
                return
            }
            UserDefaults.standard.set(dest, forKey: Sauvegarde.cleDerniere)
            // OneDrive n'est relancé qu'une fois la bonne version en place : une autre version qui
            // tourne même quelques minutes remet des traces, et il faudrait tout renettoyer.
            var pret = true
            var bilan = RemiseAZero.executer(simulation: false, relancer: choix == .garder, progress: self.setStep)
            if let pkg {
                let r = Installation.installer(choix, pkg: pkg.pkg, empreinte: pkg.empreinte, progress: self.setStep)
                bilan = r.bilan + bilan
                pret = r.ok
                if r.ok {
                    self.setStep("Relance de OneDrive…")
                    OneDrive.launch()
                }
            }
            if pret { bilan += ["Ensuite, dans l'ordre : 1) connectez le compte dans OneDrive, en gardant l'emplacement de dossier proposé ;",
                      "2) « Vérifier » puis « Réparer » remettent les bibliothèques partagées, sans passer par le site SharePoint ;",
                      "3) attendez 5 à 10 minutes, puis « Vérifier » : l'app compare OneDrive avec la sauvegarde ;",
                      "4) « Raccourcis » refait les alias du Bureau et les favoris du Finder."] }
            DispatchQueue.main.async {
                self.messages = ["Sauvegarde vérifiée : \(display(dest)) (\(Sauvegarde.go(mesure.octets)))."] + bilan
                self.report = Report()
                self.screen = .home
            }
        }
    }

    func openJournal() {
        if exists(journal.textURL.path) { NSWorkspace.shared.open(journal.textURL) }
    }
}
