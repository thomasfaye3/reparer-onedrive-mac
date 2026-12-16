import Foundation

/// Un fichier ou dossier dont le nom est refusé par OneDrive.
struct NameIssue: Identifiable {
    let id = UUID()
    let library: String      // nom court de la bibliothèque
    let path: String         // chemin complet sur le disque
    let relative: String     // chemin dans la bibliothèque
    let isDir: Bool
    let prefix: String       // début du chemin en ligne
    let reasons: [String]
    var proposal: String     // nouveau nom, modifiable
    var selected = false

    var display: String { relative.replacingOccurrences(of: ":", with: "/") }
    var lengthOnly: Bool { reasons.count == 1 && reasons[0].hasPrefix("chemin trop long") }
    var proposalIsValid: Bool {
        let p = proposal.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return false }
        let dir = (relative as NSString).deletingLastPathComponent
        return NameRules.check(p.replacingOccurrences(of: "/", with: ":"), relDir: dir, isDir: isDir, prefix: prefix).reasons.isEmpty
    }
}

enum NameRules {
    static let limit = 400
    static let forbidden: [Character] = ["\"", "*", ":", "<", ">", "?", "\\", "|"]

    /// Longueur telle que SharePoint la compte.
    static func length(_ s: String) -> Int { s.precomposedStringWithCanonicalMapping.utf16.count }

    /// Problèmes d'un nom et nom proposé (vide si aucune proposition n'est possible).
    /// « : » sur le disque correspond au « / » affiché par le Finder.
    static func check(_ name: String, relDir: String, isDir: Bool, prefix: String) -> (reasons: [String], proposal: String) {
        var new = name.precomposedStringWithCanonicalMapping
        var reasons: [String] = []

        let bad = forbidden.filter { new.contains($0) }
        if !bad.isEmpty {
            reasons.append("caractère interdit " + bad.map { $0 == ":" ? "/" : String($0) }.joined(separator: " "))
            new = replace(new, "\\s*:\\s*", " - ")
            new = new.replacingOccurrences(of: "\"", with: "'")
            new = replace(new, "[\\\\|]", "-")
            new = replace(new, "[*?<>]", "")
            new = replace(new, "-{2,}", "-")
            new = replace(new, " {2,}", " ")
            new = replace(new, "[\\s-]+(\\.[^.]+)$", "$1")
            new = replace(new, "^[\\s-]+|[\\s-]+$", "")
        }
        if new.range(of: "^\\s|\\s$", options: .regularExpression) != nil {
            reasons.append("espace au début ou à la fin")
            new = replace(new, "^\\s+|\\s+$", "")
        }
        if new.hasSuffix(".") {
            reasons.append("point à la fin")
            new = replace(new, "[.\\s]+$", "")
        }
        let stemBase = String(new.prefix { $0 != "." })
        if stemBase.uppercased().range(of: "^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$", options: .regularExpression) != nil {
            reasons.append("nom réservé (\(stemBase))")
            new = stemBase + "_" + new.dropFirst(stemBase.count)
        }
        if new.range(of: "_vti_", options: .caseInsensitive) != nil {
            reasons.append("contient _vti_")
            new = new.replacingOccurrences(of: "_vti_", with: "_vti-", options: .caseInsensitive)
        }
        if new.lowercased() == "desktop.ini" || new.lowercased().hasSuffix(".lock") {
            reasons.append("nom réservé")
            new += "_"
        }
        if new.isEmpty { new = "Sans nom" }

        let base = length(prefix) + 1 + (relDir.isEmpty ? 0 : length(relDir) + 1)
        let total = base + length(new)
        if total > limit {
            reasons.append("chemin trop long (\(total) caractères, maximum \(limit))")
            var stem = new, ext = ""
            if !isDir, let r = new.range(of: "\\.[^.\\s]{1,10}$", options: .regularExpression) {
                stem = String(new[..<r.lowerBound])
                ext = String(new[r])
            }
            let keep = length(stem) - (total - limit)
            new = keep >= 8 ? replace(String(stem.prefix(keep)), "[\\s.-]+$", "") + ext : ""
        }
        return (reasons, new)
    }

    /// Parcourt les éléments présents sur le Mac. Les éléments « en ligne uniquement » viennent du
    /// cloud : leur nom est déjà accepté, et on ne les ouvre pas pour ne rien télécharger.
    static func scan(root: String, prefix: String, library: String, illisible: (String) -> Void = { _ in }) -> [NameIssue] {
        var issues: [NameIssue] = []
        var queue: [(abs: String, rel: String)] = [(root, "")]
        while !queue.isEmpty {
            let (abs, rel) = queue.removeFirst()
            guard let noms = try? FileManager.default.contentsOfDirectory(atPath: abs) else { illisible(abs); continue }
            for n in noms.sorted() {
                if n.hasPrefix(".") || n == "Icon\r" || n.hasPrefix("~$") { continue }
                let p = abs + "/" + n
                if isOnlineOnly(p) || isSymlink(p) { continue }
                let dir = isDirectory(p)
                let relPath = rel.isEmpty ? n : rel + "/" + n
                let (reasons, proposal) = check(n, relDir: rel, isDir: dir, prefix: prefix)
                if !reasons.isEmpty {
                    // corriger un dossier corrige aussi tout son contenu
                    issues.append(NameIssue(library: library, path: p, relative: relPath, isDir: dir,
                                            prefix: prefix, reasons: reasons,
                                            proposal: proposal.replacingOccurrences(of: ":", with: "/")))
                } else if dir {
                    queue.append((p, relPath))
                }
            }
        }
        return issues
    }
}
