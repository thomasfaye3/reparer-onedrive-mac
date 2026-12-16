import SwiftUI

/// Nuage OneDrive. Quand ça travaille : flèches et anneau qui tournent. Quand ça surveille : flèches immobiles.
/// La coche n'apparaît qu'une fois le suivi terminé avec tout synchronisé, et elle ne tourne jamais.
struct SpinningCloud: View {
    let phase: SyncMonitor.Phase

    var working: Bool {
        if case .forcing = phase { return true }
        if case .syncing = phase { return true }
        return false
    }

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            if working { Spinner(lineWidth: 4) }
            Image(systemName: "cloud.fill")
                .font(.system(size: 54))
                .foregroundStyle(LinearGradient(colors: [.oneDriveSky, .oneDrive], startPoint: .top, endPoint: .bottom))
                .opacity(phase == .stopped ? 0.5 : 1)
            Group {
                if phase == .done {
                    Image(systemName: "checkmark")
                } else if phase == .blocked || phase == .incomplete {
                    Image(systemName: "exclamationmark")
                } else if working {
                    Spinner(symbol: "arrow.triangle.2.circlepath")
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .offset(y: 3)
        }
        .frame(width: 140, height: 140)
    }
}

/// Élément qui tourne sur lui-même tant qu'il est affiché (anneau, ou symbole s'il y en a un).
struct Spinner: View {
    var symbol: String? = nil
    var lineWidth: CGFloat = 4
    @State private var turn = false

    var body: some View {
        Group {
            if let symbol {
                Image(systemName: symbol)
            } else {
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color.oneDrive, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(4)
            }
        }
        .rotationEffect(.degrees(turn ? 360 : 0))
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { turn = true } }
    }
}

struct SyncView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var monitor: SyncMonitor
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var status: String {
        switch monitor.phase {
        case .forcing:
            return "Synchronisation forcée en cours…"
        case .syncing:
            return monitor.locations.contains { $0.errors > 0 } ? "OneDrive synchronise… (certains éléments sont en erreur)" : "OneDrive synchronise…"
        case .blocked:
            return "Des éléments sont bloqués en erreur et rien ne se synchronise.\nVérifiez les noms refusés ou redémarrez OneDrive."
        case .watching(let left):
            return "Surveillance en cours : rien en attente pour le moment.\nArrêt automatique dans \(left / 60):\(String(format: "%02d", left % 60)) si rien ne bouge."
        case .done:
            return "Tout est synchronisé.\nSuivi arrêté automatiquement après 5 minutes sans activité."
        case .incomplete:
            return "Rien en attente là où le contrôle est possible, mais un emplacement n'a pas pu être contrôlé.\nFaites « Vérifier »."
        case .stopped:
            return "Suivi arrêté."
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Header(title: "Synchronisation",
                   subtitle: "Chaque étape et chaque dossier qui se synchronise s'affichent à droite, et sont notés dans le journal.")
            HStack(alignment: .top, spacing: 16) {
                // gauche : état
                VStack(spacing: 16) {
                    SpinningCloud(phase: monitor.phase)
                    Text(status).monospacedDigit().foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if monitor.phase == .syncing(long: true) || monitor.phase == .blocked {
                        VStack(spacing: 8) {
                            Text(monitor.phase == .blocked
                                 ? "Le suivi continue tant que le problème n'est pas réglé. Vous pouvez l'arrêter quand vous voulez."
                                 : "La synchronisation dure depuis plus de 5 minutes. Le suivi continue tant que OneDrive travaille.")
                                .multilineTextAlignment(.center)
                            Button("Arrêter le suivi") { monitor.stop() }.buttonStyle(.bordered)
                        }
                        .padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                    }
                    Panel {
                        List {
                            Section("Emplacements") {
                                ForEach(monitor.locations) { l in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(l.name)
                                        Text(l.summary).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                                if monitor.locations.isEmpty {
                                    Text(monitor.busy ? "Après le redémarrage de OneDrive…" : "Aucun").foregroundStyle(.secondary)
                                }
                            }
                            Section("Dossiers en activité") {
                                Text("\(monitor.activities.count)").font(.title2).monospacedDigit()
                            }
                        }
                    }
                }
                .frame(width: 300)

                // droite : journal en direct
                Panel {
                    ScrollViewReader { proxy in
                        List {
                            Section("Journal") {
                                if monitor.log.isEmpty { Text("En attente…").foregroundStyle(.secondary) }
                                ForEach(monitor.log) { line in
                                    LogRow(line: line, time: Self.time.string(from: line.date)).id(line.id)
                                }
                            }
                        }
                        .onChange(of: monitor.log.count) { _ in
                            if let last = monitor.log.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                        }
                    }
                }
            }
            HStack {
                Button("Retour") { model.leaveSync() }.buttonStyle(.bordered).disabled(monitor.busy)
                Button("Ouvrir le journal") { model.openJournal() }.buttonStyle(.bordered)
                Spacer()
                if monitor.running {
                    Button("Arrêter le suivi") { monitor.stop() }.buttonStyle(.bordered)
                } else if !monitor.busy {
                    Button("Reprendre le suivi") { model.openSync() }.buttonStyle(.bordered)
                }
                Button("Forcer la synchronisation") { model.forceSync() }
                    .buttonStyle(.borderedProminent).tint(.oneDrive)
                    .disabled(monitor.busy)
            }
            .controlSize(.large)
        }
    }
}

struct LogRow: View {
    let line: SyncMonitor.LogLine
    let time: String
    var symbol: String {
        switch line.kind {
        case .step: return "arrow.right.circle"
        case .ok: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle.fill"
        case .folder: return "folder"
        case .change: return "arrow.triangle.2.circlepath"
        case .info: return "info.circle"
        }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(time).monospacedDigit().foregroundStyle(.tertiary)
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(line.kind == .warning ? Color.primary : line.kind == .info ? Color.secondary : Color.oneDrive)
            Text(line.text).lineLimit(3).textSelection(.enabled)
        }
    }
}
