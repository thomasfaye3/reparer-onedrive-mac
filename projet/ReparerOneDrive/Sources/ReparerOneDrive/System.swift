import Foundation

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let app = "/Applications/OneDrive.app"
    static let groupContainer = home + "/Library/Group Containers/UBF8T346G9.OneDriveStandaloneSuite"
    static let plist = groupContainer + "/Library/Preferences/UBF8T346G9.OneDriveStandaloneSuite.plist"
    static let settings = home + "/Library/Application Support/OneDrive/settings/Business1"
    static let logs = home + "/Library/Logs/OneDrive/Business1"
    static let cloud = home + "/Library/CloudStorage"
    static let savedLibraries = home + "/.onedrive-bibliotheques.tsv"
    static let support = home + "/Library/Application Support/Reparer OneDrive"
    static let aside = home + "/OneDrive - mis à l'écart"
}

/// Lance une commande et renvoie sa sortie, avec un délai maximum.
@discardableResult
func run(_ path: String, _ args: [String], timeout: TimeInterval = 60) -> (status: Int32, out: String) {
    let started = Date()
    let command = ([path] + args).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe(), errPipe = Pipe()
    p.standardOutput = pipe
    p.standardError = errPipe
    do { try p.run() } catch {
        Diag.error("commande", "\(command) : impossible de lancer — \(Diag.describe(error))")
        return (-1, "")
    }
    var data = Data(), errData = Data()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        data = pipe.fileHandleForReading.readDataToEndOfFile()
        done.signal()
    }
    let errFini = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); errFini.signal() }
    var timedOut = false
    if done.wait(timeout: .now() + timeout) == .timedOut {
        timedOut = true
        p.terminate()
        done.wait()
    }
    p.waitUntilExit()
    let ms = Int(Date().timeIntervalSince(started) * 1000)
    let err = errFini.wait(timeout: .now() + 2) == .timedOut ? ""
        : String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let summary = "\(command) → code \(p.terminationStatus), \(data.count) octets, \(ms) ms"
        + (timedOut ? ", ARRÊTÉE après \(Int(timeout)) s" : "") + (err.isEmpty ? "" : ", erreur : \(err.prefix(300))")
    if timedOut || p.terminationStatus != 0 { Diag.warn("commande", summary) } else { Diag.detail("commande", summary) }
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func xattr(_ path: String, _ name: String) -> String? {
    let size = getxattr(path, name, nil, 0, 0, 0)
    guard size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard getxattr(path, name, &buf, size, 0, 0) == size else { return nil }
    while buf.last == 0 { buf.removeLast() }   // macOS termine certaines valeurs par un caractère nul
    return String(decoding: buf, as: UTF8.self)
}

/// Fichier « en ligne uniquement » : il est dans le cloud mais pas sur le Mac.
func isOnlineOnly(_ path: String) -> Bool {
    var st = stat()
    guard lstat(path, &st) == 0 else { return false }
    return st.st_flags & 0x4000_0000 != 0
}

func isSymlink(_ path: String) -> Bool {
    var st = stat()
    return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
}

func isDirectory(_ path: String) -> Bool {
    var st = stat()
    return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
}

func children(_ path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
}

func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: path)
}

func replace(_ s: String, _ pattern: String, _ template: String) -> String {
    s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
}

func matches(_ pattern: String, in s: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
    return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
        Range($0.range(at: 1), in: s).map { String(s[$0]) }
    }
}

/// Code HTTP d'une adresse, ou nil si elle est injoignable.
func httpStatus(_ url: String) -> Int? {
    guard let u = URL(string: url) else { return nil }
    var req = URLRequest(url: u, timeoutInterval: 15)
    req.httpMethod = "HEAD"
    var code: Int?
    var failure: Error?
    var finalURL: String?
    let started = Date()
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { _, resp, err in
        code = (resp as? HTTPURLResponse)?.statusCode
        finalURL = resp?.url?.absoluteString
        failure = err
        done.signal()
    }.resume()
    done.wait()
    let ms = Int(Date().timeIntervalSince(started) * 1000)
    if let code {
        Diag.detail("réseau", "HEAD \(url) → HTTP \(code) en \(ms) ms" + (finalURL != url ? " (arrivée : \(finalURL ?? "?"))" : ""))
    } else {
        Diag.warn("réseau", "HEAD \(url) → injoignable en \(ms) ms : \(failure.map(Diag.describe) ?? "pas de réponse")")
    }
    return code
}

/// Chemin lisible : « ~ » pour le dossier personnel et « / » comme dans le Finder.
func display(_ path: String) -> String {
    var p = path
    if p.hasPrefix(Paths.home) { p = "~" + p.dropFirst(Paths.home.count) }
    return p.replacingOccurrences(of: ":", with: "/")
}

/// Chemin réel tel que macOS le signale (« /var » devient « /private/var »).
func realPath(_ path: String) -> String {
    guard let r = realpath(path, nil) else { return path }
    defer { free(r) }
    return String(cString: r)
}
