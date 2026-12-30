import SwiftUI

@main
enum Main {
    static func main() {
        Diag.startSession()
        Diag.info("app", "arguments : \(CommandLine.arguments.dropFirst().joined(separator: " "))")
        if CommandLine.arguments.contains("--selftest") {
            let ok = SelfTest.run()
            Diag.flush()
            exit(ok ? 0 : 1)
        }
        if CommandLine.arguments.contains("--simuler-remise") {   // ce que ferait la remise à zéro, sans rien toucher
            let m = Sauvegarde.mesurer(progress: { print($0) })
            let libre = Sauvegarde.libre(Paths.home) ?? 0
            print("À sauvegarder : \(m.fichiers.count) fichier(s), \(Sauvegarde.go(m.octets)) ; il faut \(Sauvegarde.go(Sauvegarde.besoin(m.octets))) ; libre sur le Mac \(Sauvegarde.go(libre)) → "
                  + (Sauvegarde.tientSurLeMac(m.octets, libre: libre) ? "sauvegarde sur le Mac" : "disque externe ou lecteur réseau nécessaire"))
            RemiseAZero.elements().forEach { print("  à effacer : \(display($0))") }
            RemiseAZero.archives().forEach { print("  archive laissée en place : \(display($0))") }
            RemiseAZero.executer(simulation: true, progress: { _ in }).forEach { print($0) }
            RemiseAZero.illisibles().forEach { print("  ILLISIBLE (macOS refuse la lecture) : \(display($0))") }
            print("Ancien OneDrive \(Installation.ancienne) : " + (Installation.fourni().map { "fourni et vérifié (\(display($0)))" } ?? "PAS fourni avec l'app, il faudrait le télécharger"))
            Diag.flush()
            exit(0)
        }
        if CommandLine.arguments.contains("--raccourcis") {   // inventaire des raccourcis, sans rien changer
            print("OneDrive \(OneDrive.version) · \(Installation.rangement()) · mises à jour \(Installation.majBloquees() ? "bloquées" : "actives")")
            Raccourcis.portes().forEach { print("  porte : \(display($0.chemin)) → \(display($0.cible))") }
            for i in Raccourcis.inventaire() {
                print("  \(i.etat.rawValue) · \(i.genre.rawValue) · \(display(i.chemin)) → \(display(i.cible))" + (i.nouvelle.map { " ⇒ \(display($0))" } ?? ""))
            }
            Diag.flush()
            exit(0)
        }
        if CommandLine.arguments.contains("--verifier") {   // bilan réel dans le terminal, sans rien réparer
            let r = Checker(progress: { _ in }).run()
            let mark: [RowState: String] = [.ok: "✅", .info: "ℹ️ ", .working: "⏳", .problem: "❌"]
            for s in r.sections {
                print("=== \(s.title)")
                for row in s.rows { print("  \(mark[row.state]!) \(row.title)" + (row.detail.isEmpty ? "" : " — \(row.detail)")) }
            }
            r.issues.forEach { print("  • [\($0.library)] \($0.display) : \($0.reasons.joined(separator: "; ")) → \($0.proposal)") }
            print("\n\(r.problems) problème(s)" + (r.repairs.isEmpty ? "" : ", réparation automatique possible"))
            Diag.flush()
            exit(r.problems == 0 ? 0 : 1)
        }
        ReparerApp.main()
    }
}

/// La croix quitte vraiment l'app. Si une réparation est en cours, elle se termine d'abord.
final class Fermeture: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model?.occupe == true else { return .terminateNow }
        Diag.info("app", "fermeture demandée pendant une action : on attend sa fin")
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] t in
            guard self?.model?.occupe != true else { return }
            t.invalidate()
            sender.reply(toApplicationShouldTerminate: true)
        }
        RunLoop.main.add(t, forMode: .common)
        return .terminateLater
    }
}

struct ReparerApp: App {
    @NSApplicationDelegateAdaptor(Fermeture.self) private var fermeture
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Réparer OneDrive") {
            ContentView().environmentObject(model)
                .onAppear { fermeture.model = model }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.monitor.stop()
                    Diag.info("app", "fermeture de l'application")
                    Diag.flush()
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .windowArrangement) {
                Divider()
                Button("Journal de diagnostic") { NSWorkspace.shared.open(URL(fileURLWithPath: Diag.currentFile)) }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Dossier des diagnostics") { NSWorkspace.shared.open(URL(fileURLWithPath: Diag.dir)) }
                Button("Journal des actions") { NSWorkspace.shared.open(model.journal.textURL) }
                Divider()
                Button("Exporter la liste des bibliothèques…") { model.exportLibraries() }
                Button("Importer une liste de bibliothèques…") { model.importLibraries() }
            }
        }
    }
}
