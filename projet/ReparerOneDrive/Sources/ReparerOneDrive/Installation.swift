import Foundation

/// Version de OneDrive : laquelle tourne, comment elle range ses dossiers, et sa (ré)installation.
/// L'ancienne version est gardée par le projet (réserve GitHub) : Microsoft peut la retirer de son site.
/// Elle n'est plus dans l'app (400 Mo) ; un pkg posé à côté de l'app est quand même pris en premier.
enum Installation {
    enum Choix: String, CaseIterable, Identifiable {
        case garder, ancienne, derniere
        var id: Self { self }
    }

    /// Dernière version Mac avant le « Native Sync Engine » (arrivé en 26.189), qui gère moins bien les bibliothèques partagées.
    static let ancienne = "26.173.0906.0008"
    static let pkgAncienne = "OneDrive-\(ancienne).pkg"
    static let empreinteAncienne = "cc0270130dc32cf92d27a52a145639a6cbbf0e88287a1b5603be4292af9da66a"
    static let adresseAncienne = "https://oneclient.sfx.ms/Mac/Installers/\(ancienne)/universal/OneDrive.pkg"
    /// Copie gardée par le projet (Microsoft peut retirer la sienne) : page « installateurs » du dépôt public.
    static let adresseReserve = "https://github.com/thomasfaye3/reparer-onedrive-mac/releases/download/installateurs/\(pkgAncienne)"
    static let adresseDerniere = "https://go.microsoft.com/fwlink/?linkid=823060"
    static let signataire = "Developer ID Installer: Microsoft Corporation (UBF8T346G9)"
    static let statutSignature = "signed by a developer certificate issued by Apple for distribution"
    static let demons = ["com.microsoft.OneDriveStandaloneUpdaterDaemon", "com.microsoft.OneDriveUpdaterDaemon"]
    static let agent = "com.microsoft.OneDriveStandaloneUpdater"

    static func nouveauMoteur(_ version: String) -> Bool {
        let n = version.split(separator: ".").compactMap { Int($0) }
        return n.count >= 2 && (n[0], n[1]) >= (26, 189)
    }

    /// Lu sur le disque, jamais déduit de la version : c'est OneDrive qui décide quand il change.
    static func rangement() -> String {
        let e = Sauvegarde.racines().map { ($0 as NSString).lastPathComponent }
        if e.contains(where: Raccourcis.estPartageAncien) { return "ancien rangement (un dossier « Bibliothèques partagées »)" }
        if e.contains(where: { $0.contains("–") }) { return "nouveau rangement (un dossier par bibliothèque)" }
        return "aucune bibliothèque partagée sur ce Mac"
    }

    static func estDesactive(_ label: String, dans sortie: String) -> Bool {
        sortie.components(separatedBy: "\n").contains {
            $0.contains("\"\(label)\"") && ($0.contains("disabled") || $0.contains("=> true"))
        }
    }

    /// Vrai seulement si les trois services de mise à jour sont désactivés (contrôle, pas supposition :
    /// un oubli a déjà fait remonter OneDrive tout seul en quatre jours).
    static func majBloquees() -> Bool {
        let sys = run("/bin/launchctl", ["print-disabled", "system"]).out
        let usr = run("/bin/launchctl", ["print-disabled", "gui/\(getuid())"]).out
        return demons.allSatisfy { estDesactive($0, dans: sys) } && estDesactive(agent, dans: usr)
    }

    /// Signature Microsoft reconnue, et empreinte attendue si on en connaît une.
    /// Renvoie l'empreinte SHA-256 du fichier contrôlé (le script root exigera exactement celle-là), ou nil.
    static func verifier(_ pkg: String, attendue: String?) -> String? {
        let s = run("/usr/sbin/pkgutil", ["--check-signature", pkg], timeout: 600)
        guard s.status == 0, s.out.contains(signataire), s.out.contains(statutSignature) else {
            Diag.error("installation", "signature Microsoft non reconnue : \(display(pkg))")
            return nil
        }
        let h = String(run("/usr/bin/shasum", ["-a", "256", pkg], timeout: 600).out.prefix(64))
        guard h.count == 64, h.allSatisfy(\.isHexDigit), attendue == nil || attendue == h else {
            Diag.error("installation", "empreinte inattendue : \(display(pkg))")
            return nil
        }
        return h
    }

    /// L'ancienne version rangée dans l'app (ou posée à côté d'elle), signature et empreinte contrôlées.
    static func fourni() -> String? {
        [Bundle.main.resourcePath, Bundle.main.bundleURL.deletingLastPathComponent().path].compactMap { $0 }
            .map { $0 + "/" + pkgAncienne }.first { exists($0) && verifier($0, attendue: empreinteAncienne) != nil }
    }

    /// Installateur vérifié, prêt AVANT qu'on efface quoi que ce soit. nil = on ne touche à rien.
    static func preparer(_ choix: Choix, progress: (String) -> Void) -> (pkg: String, empreinte: String)? {
        if choix == .ancienne {
            progress("Recherche de l'installateur OneDrive \(ancienne) à côté de l'app…")
            if let p = fourni() { return (p, empreinteAncienne) }
        }
        let dir = NSTemporaryDirectory() + "reparer-onedrive-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let pkg = dir + "/OneDrive.pkg"
        // L'ancienne version : d'abord la réserve du projet sur GitHub, puis Microsoft tant qu'il la laisse en ligne.
        let sources = choix == .ancienne ? [("dans la réserve du projet sur GitHub", adresseReserve), ("chez Microsoft", adresseAncienne)]
                                         : [("chez Microsoft", adresseDerniere)]
        for (ou, url) in sources {
            progress("Téléchargement de OneDrive \(ou) (400 Mo environ)…")
            guard run("/usr/bin/curl", ["--proto", "=https", "--proto-redir", "=https", "-fL", "--retry", "3", "-sS", "-o", pkg, url],
                      timeout: 3600).status == 0 else { continue }
            progress("Contrôle de l'installateur…")
            if let h = verifier(pkg, attendue: choix == .ancienne ? empreinteAncienne : nil) { return (pkg, h) }
        }
        return nil
    }

    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Ce qui tourne avec les droits administrateur. L'installateur est d'abord copié dans un dossier
    /// réservé à root ; sa signature ET son empreinte sont recontrôlées là : personne ne peut l'échanger
    /// entre le contrôle et l'installation, même contre un autre installateur signé Microsoft.
    static func scriptAdmin(pkg: String, empreinte: String, bloquer: Bool) -> String {
        "set -e; T=$(/usr/bin/mktemp -d); trap '/bin/rm -rf \"$T\"' EXIT; /bin/cp \(q(pkg)) \"$T/OneDrive.pkg\"; "
            + "S=$(/usr/sbin/pkgutil --check-signature \"$T/OneDrive.pkg\"); "
            + "echo \"$S\" | /usr/bin/grep -qF \(q(signataire)); echo \"$S\" | /usr/bin/grep -qF \(q(statutSignature)); "
            + "H=$(/usr/bin/shasum -a 256 \"$T/OneDrive.pkg\" | /usr/bin/cut -d' ' -f1); [ \"$H\" = \(q(empreinte)) ]; "
            + "/bin/rm -rf /Applications/OneDrive.app; /usr/sbin/installer -pkg \"$T/OneDrive.pkg\" -target /; "
            + demons.map { "/bin/launchctl \(bloquer ? "disable" : "enable") system/\($0)" }.joined(separator: "; ")
    }

    /// Fenêtre de mot de passe de macOS (jamais de sudo).
    static func admin(_ script: String, invite: String) -> Bool {
        func a(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        return run("/usr/bin/osascript", ["-e", "do shell script \"\(a(script))\" with prompt \"\(a(invite))\" with administrator privileges"],
                   timeout: 1800).status == 0
    }

    /// Installe, règle les mises à jour, puis CONTRÔLE le résultat.
    static func installer(_ choix: Choix, pkg: String, empreinte: String, progress: (String) -> Void) -> (ok: Bool, bilan: [String]) {
        let bloquer = choix == .ancienne
        // un installateur téléchargé (400 Mo) ne reste pas sur le Mac
        defer { if pkg.hasPrefix(NSTemporaryDirectory()) { try? FileManager.default.removeItem(atPath: (pkg as NSString).deletingLastPathComponent) } }
        progress("Installation de OneDrive : macOS demande le mot de passe administrateur…")
        guard admin(scriptAdmin(pkg: pkg, empreinte: empreinte, bloquer: bloquer),
                    invite: "Réparer OneDrive installe OneDrive " + (bloquer ? "\(ancienne) et bloque ses mises à jour." : "(dernière version).")) else {
            return (false, [exists(Paths.app)
                ? "Installation de OneDrive non terminée (mot de passe refusé ou annulé, ou réglage en échec). OneDrive n'a PAS été relancé. Recommencez la remise à zéro."
                : "ATTENTION : OneDrive n'est PLUS installé, l'installation a échoué en route. Recommencez la remise à zéro, ou réinstallez OneDrive depuis le site de Microsoft."])
        }
        run("/bin/launchctl", [bloquer ? "disable" : "enable", "gui/\(getuid())/\(agent)"])
        run("/usr/bin/pluginkit", ["-e", "use", "-i", "com.microsoft.OneDrive.FinderSync"])
        var bilan = ["OneDrive \(OneDrive.version) installé."]
        if bloquer {
            if !ancienne.hasPrefix(OneDrive.version) { bilan.append("ATTENTION : version attendue \(ancienne), trouvée \(OneDrive.version).") }
            bilan.append(majBloquees() ? "Mises à jour de OneDrive bloquées (contrôlé)."
                                       : "ATTENTION : le blocage des mises à jour n'est pas confirmé. OneDrive risque de remonter tout seul.")
        }
        bilan.forEach { Diag.info("installation", $0) }
        return (true, bilan)
    }
}
