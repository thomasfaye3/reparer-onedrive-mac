import Foundation
import CoreServices

/// Suivi en direct : dossiers où des fichiers changent (macOS les signale au fil de l'eau),
/// opérations en attente de chaque emplacement OneDrive, et journal de tout ce qui se passe.
final class SyncMonitor: ObservableObject {
    struct Activity: Identifiable {
        let id: String              // bibliothèque + dossier
        let library: String
        let folder: String
        var count: Int
        let first: Date
        var last: Date
        var lastLogged: Date
    }

    struct Location: Identifiable, Equatable {
        let id: String              // emplacement dans ~/Library/CloudStorage
        let name: String
        var uploads = 0
        var downloads = 0
        var errors = 0
        var known = false
        var introuvable = false     // bibliothèque dont on n'a pas trouvé le dossier : elle n'est PAS suivie
        var summary: String {
            introuvable ? "Dossier introuvable : pas suivie"
                : !known ? "État non disponible"
                : uploads + downloads + errors == 0 ? "Tout est synchronisé"
                : "\(uploads) envoi(s) · \(downloads) téléchargement(s) · \(errors) erreur(s)"
        }
    }

    struct Watched {
        let dir: String
        let root: String
        let library: String
    }

    struct LogLine: Identifiable {
        enum Kind { case step, ok, warning, folder, change, info }
        let id = UUID()
        let date = Date()
        let kind: Kind
        let text: String
    }

    @Published var activities: [Activity] = []
    @Published var locations: [Location] = []
    @Published var log: [LogLine] = []
    @Published var running = false
    @Published var busy = false             // synchronisation forcée en cours
    @Published var lastEventAt: Date?
    @Published var startedAt: Date?
    @Published var phase: Phase = .stopped

    /// Ce que montre l'écran : ça travaille, ça surveille sans rien en attente, ou c'est fini.
    enum Phase: Equatable {
        case forcing                 // redémarrage et relecture en cours
        case syncing(long: Bool)     // OneDrive envoie ou télécharge vraiment (long : depuis plus de 5 minutes)
        case blocked                 // des éléments sont en erreur et rien ne bouge : rien ne tourne
        case watching(remaining: Int) // rien en attente : arrêt automatique dans N secondes
        case done                    // arrêté automatiquement, tout est synchronisé
        case incomplete              // arrêté automatiquement, mais un emplacement n'a pas pu être contrôlé
        case stopped                 // arrêté par l'utilisateur
    }

    /// Durée sans aucune activité avant l'arrêt automatique, et durée au-delà de laquelle on prévient.
    static let calmLimit: TimeInterval = 300
    static let longLimit: TimeInterval = 300

    private let journal: Journal
    private var watched: [Watched] = []
    private var stream: FSEventStreamRef?
    private var timer: Timer?
    private var ticker: Timer?
    private var calmSince: Date?
    private var warnedLong = false

    init(journal: Journal) { self.journal = journal }

    /// Calme = rien à envoyer ni à télécharger, aucune erreur, et aucun changement depuis 10 secondes.
    static func isCalm(locations: [Location], lastEventAt: Date?, now: Date) -> Bool {
        !locations.contains { $0.uploads + $0.downloads + $0.errors > 0 }
            && (lastEventAt.map { now.timeIntervalSince($0) >= 10 } ?? true)
    }

    /// Vrai transfert en cours : envois, téléchargements, ou fichiers qui changent depuis moins de 10 secondes.
    static func isTransferring(locations: [Location], lastEventAt: Date?, now: Date) -> Bool {
        locations.contains { $0.uploads + $0.downloads > $0.errors }
            || (lastEventAt.map { now.timeIntervalSince($0) < 10 } ?? false)
    }

    static func phase(calm: Bool, transferring: Bool, calmSince: Date?, startedAt: Date, now: Date) -> Phase {
        if calm, let since = calmSince {
            let left = Int((calmLimit - now.timeIntervalSince(since)).rounded(.up))
            return left <= 0 ? .done : .watching(remaining: left)
        }
        if !calm && !transferring { return .blocked }
        return .syncing(long: now.timeIntervalSince(startedAt) > longLimit)
    }

    /// Chaque seconde : met à jour l'état affiché, prévient au bout de 5 minutes d'activité,
    /// arrête le suivi après 5 minutes sans aucune activité.
    private func tick() {
        guard running, let started = startedAt else { return }
        let now = Date()
        let calm = Self.isCalm(locations: locations, lastEventAt: lastEventAt, now: now)
        if calm { calmSince = calmSince ?? now } else { calmSince = nil }
        let moving = Self.isTransferring(locations: locations, lastEventAt: lastEventAt, now: now)
        let p = Self.phase(calm: calm, transferring: moving, calmSince: calmSince, startedAt: started, now: now)
        if p == .blocked && phase != .blocked {
            say(.warning, "Des éléments sont bloqués en erreur et rien ne se synchronise. Le suivi continue ; il peut être arrêté à tout moment.")
        }
        if case .syncing(long: true) = p, !warnedLong {
            warnedLong = true
            say(.info, "Suivi en cours depuis plus de 5 minutes : OneDrive synchronise encore. Le suivi continue ; il peut être arrêté à tout moment.")
        }
        if p == .done {
            let oubli = Self.nonControles(locations)
            oubli.isEmpty ? say(.ok, "Tout est synchronisé depuis 5 minutes sans aucune activité : suivi arrêté automatiquement")
                          : say(.warning, "Rien en attente là où c'est contrôlé, mais état INCONNU pour : \(oubli.joined(separator: ", ")). Suivi arrêté.")
            stop()
            phase = oubli.isEmpty ? .done : .incomplete
            return
        }
        if p != phase { phase = p }
    }

    /// Ajoute une ligne au journal affiché et au journal écrit. Peut être appelé depuis n'importe quel fil.
    func say(_ kind: LogLine.Kind, _ text: String) {
        journal.note(text)
        Diag.log(kind == .warning ? "ATTENTION" : "INFO", "suivi", text)
        DispatchQueue.main.async {
            self.log.append(LogLine(kind: kind, text: text))
            if self.log.count > 1000 { self.log.removeFirst(self.log.count - 1000) }
        }
    }

    func clearLog() { log = [] }

    /// Avant un nouveau suivi : le résultat du précédent ne doit pas rester à l'écran.
    func effacerResultat() {
        guard !running, !busy else { return }
        locations = []
        phase = .syncing(long: false)
    }

    /// Bibliothèques synchronisées et leur dossier local.
    static func libraries() -> [Watched] {
        OneDrive.syncedLibraries().compactMap { lib in
            OneDrive.localFolder(lib).map { Watched(dir: $0.dir, root: $0.root, library: lib.shortName) }
        }
    }

    /// Bibliothèques attendues dont le dossier n'est pas trouvé : à dire, jamais à passer sous silence.
    static func introuvables() -> [String] {
        let actuelles = OneDrive.syncedLibraries()
        let retenues = OneDrive.savedLibraries().filter { s in !actuelles.contains { $0.listId == s.listId } }
        return (actuelles + retenues).filter { OneDrive.localFolder($0) == nil }.map(\.title)
    }

    /// Emplacements dont on ne peut pas dire « Tout est synchronisé ».
    static func nonControles(_ l: [Location]) -> [String] {
        l.isEmpty ? ["OneDrive (aucun dossier trouvé)"] : l.filter { $0.introuvable || !$0.known }.map(\.name)
    }

    static func locationName(_ root: String) -> String {
        let base = (root as NSString).lastPathComponent
        if base.contains("Biblioth") || base.contains("SharedLibraries") { return "Bibliothèques partagées" }
        return base.contains("–") ? String(base.dropFirst("OneDrive-".count)) : "OneDrive (espace personnel)"
    }

    /// Bibliothèque et dossier concernés par un changement signalé par macOS (nil si à ignorer).
    static func folder(for path: String, isFile: Bool, in watched: [Watched]) -> (library: String, folder: String)? {
        let p = path.precomposedStringWithCanonicalMapping
        let name = (p as NSString).lastPathComponent
        if name.hasPrefix(".") || name.hasPrefix("~$") || name == "Icon\r" { return nil }
        let folderPath = isFile ? (p as NSString).deletingLastPathComponent : p
        for w in watched.sorted(by: { $0.dir.count > $1.dir.count }) {
            let d = w.dir.precomposedStringWithCanonicalMapping
            guard folderPath == d || folderPath.hasPrefix(d + "/") else { continue }
            let rel = folderPath == d ? "" : String(folderPath.dropFirst(d.count + 1))
            if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return nil }
            return (w.library, rel.isEmpty ? "(racine)" : rel.replacingOccurrences(of: ":", with: "/"))
        }
        return nil
    }

    func start(_ libs: [Watched], introuvables: [String]) {
        stop(log: false)
        watched = libs.map { Watched(dir: realPath($0.dir), root: $0.root, library: $0.library) }
        activities = []
        locations = Array(Set(libs.map(\.root))).sorted().map { Location(id: $0, name: Self.locationName($0)) }
            + introuvables.map { Location(id: "introuvable:" + $0, name: $0, introuvable: true) }
        introuvables.forEach { say(.warning, "\($0) : dossier introuvable, cette bibliothèque n'est PAS suivie. Faites « Vérifier ».") }
        startedAt = Date()
        running = true
        calmSince = nil
        warnedLong = false
        phase = .syncing(long: false)
        say(.info, "SUIVI DE SYNCHRONISATION démarré (\(libs.map(\.library).joined(separator: ", ")))")

        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let me = Unmanaged<SyncMonitor>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let f = Array(UnsafeBufferPointer(start: flags, count: count))
            me.handle(list, f)
        }
        let dirs = watched.map(\.dir) as CFArray
        let fl = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                          | kFSEventStreamCreateFlagNoDefer)
        for w in watched { Diag.info("suivi", "surveillance de [\(w.library)] \(w.dir) (emplacement \(display(w.root)))") }
        if let s = FSEventStreamCreate(nil, callback, &ctx, dirs, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, fl) {
            FSEventStreamSetDispatchQueue(s, .main)
            let started = FSEventStreamStart(s)
            stream = s
            started ? Diag.info("suivi", "flux d'événements macOS démarré") : Diag.error("suivi", "flux d'événements macOS refusé au démarrage")
        } else {
            Diag.error("suivi", "impossible de créer le flux d'événements macOS")
        }
        refreshLocations()
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in self?.refreshLocations() }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func handle(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        let fileFlag = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile)
        for (i, p) in paths.enumerated() {
            let f = i < flags.count ? flags[i] : 0
            Diag.detail("événement", "\(p) indicateurs=0x\(String(f, radix: 16))")
            guard let (library, folder) = Self.folder(for: p, isFile: f & fileFlag != 0, in: watched)
            else { continue }
            let key = library + "/" + folder
            let now = Date()
            lastEventAt = now
            if let j = activities.firstIndex(where: { $0.id == key }) {
                activities[j].count += 1
                activities[j].last = now
                // dossier qui continue de bouger : une ligne au plus toutes les 10 secondes
                if now.timeIntervalSince(activities[j].lastLogged) > 10 {
                    activities[j].lastLogged = now
                    say(.change, "SYNCHRO  [\(library)] \(folder) : \(activities[j].count) changement(s)")
                }
            } else {
                activities.append(Activity(id: key, library: library, folder: folder, count: 1, first: now, last: now, lastLogged: now))
                say(.change, "SYNCHRO  activité dans [\(library)] \(folder)")
            }
        }
        activities.sort { $0.last > $1.last }
        if activities.count > 300 { activities.removeLast(activities.count - 300) }
    }

    private func refreshLocations() {
        let previous = locations, suivi = startedAt
        DispatchQueue.global(qos: .utility).async {
            let dump = FileProviderState.dump()
            let updated = previous.map { old -> Location in
                if old.introuvable { return old }
                var l = Location(id: old.id, name: old.name)
                let o = FileProviderState.obfuscated(old.id)
                let found = o.flatMap { FileProviderState.jobs(of: $0, in: dump) }
                Diag.detail("temps réel", "\(old.name) (\(o ?? "?")) : \(found.map { "\(Dictionary(grouping: $0, by: \.type).mapValues(\.count))" } ?? "section introuvable dans le rapport macOS")")
                if let jobs = found {
                    l.known = true
                    l.downloads = jobs.filter { FileProviderState.isDownload($0.type) }.count
                    l.uploads = jobs.count - l.downloads
                    l.errors = jobs.filter(\.error).count
                }
                // n'écrire que ce qui change
                if l.known && (!old.known || l.summary != old.summary) {
                    self.say(l.errors > 0 ? .warning : l.summary == "Tout est synchronisé" ? .ok : .step,
                             "ÉTAT  \(l.name) : \(l.summary)")
                }
                return l
            }
            DispatchQueue.main.async { if self.running && self.startedAt == suivi { self.locations = updated } }
        }
    }

    func stop(log: Bool = true) {
        if let s = stream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        stream = nil
        timer?.invalidate()
        timer = nil
        ticker?.invalidate()
        ticker = nil
        guard running else { return }
        running = false
        phase = .stopped
        if log {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            let lines = activities.sorted { $0.first < $1.first }.map {
                "    [\($0.library)] \($0.folder) : \($0.count) changement(s), \(f.string(from: $0.first)) → \(f.string(from: $0.last))"
            }
            say(.info, "SUIVI DE SYNCHRONISATION arrêté : \(activities.count) dossier(s) en activité"
                + (lines.isEmpty ? "" : "\n" + lines.joined(separator: "\n")))
        }
    }

    /// Synchronisation forcée, étape par étape, chaque étape confirmée dans le journal.
    func forceSync() {
        stop()
        clearLog()
        busy = true
        phase = .forcing
        DispatchQueue.global(qos: .userInitiated).async {
            self.say(.info, "SYNCHRONISATION FORCÉE demandée")
            self.say(.step, "Fermeture de OneDrive…")
            OneDrive.quit()
            if OneDrive.isRunning { self.say(.warning, "OneDrive ne s'est pas fermé, on continue quand même") }
            else { self.say(.ok, "OneDrive est fermé") }
            self.say(.step, "Lancement de OneDrive…")
            OneDrive.launch()
            if OneDrive.isRunning { self.say(.ok, "OneDrive est relancé (\(OneDrive.version))") }
            else { self.say(.warning, "OneDrive ne s'est pas relancé : ouvrez-le à la main") }

            let libs = Self.libraries(), absentes = Self.introuvables()
            if libs.isEmpty { self.say(.warning, "Aucune bibliothèque trouvée : OneDrive est-il connecté ?") }
            for lib in libs {
                self.say(.step, "Relecture de « \(lib.library) »")
                for c in children(lib.dir) where !c.hasPrefix(".") && c != "Icon\r" {
                    let p = lib.dir + "/" + c
                    guard isDirectory(p) else { continue }
                    let t0 = Date()
                    let n = children(p).filter { !$0.hasPrefix(".") }.count   // ouvrir le dossier relance son actualisation
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    Diag.detail("relecture", "\(p) : \(n) élément(s) en \(ms) ms, en ligne uniquement=\(isOnlineOnly(p))")
                    self.say(.folder, "Relecture  [\(lib.library)] \(c.replacingOccurrences(of: ":", with: "/")) — \(n) élément(s)")
                }
            }
            self.say(.ok, "Relecture terminée : OneDrive va maintenant synchroniser ce qui a changé")
            DispatchQueue.main.async {
                self.busy = false
                self.start(libs, introuvables: absentes)
            }
        }
    }
}
