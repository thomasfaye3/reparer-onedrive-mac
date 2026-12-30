import SwiftUI

extension Color {
    /// Bleus des nuages OneDrive.
    static let oneDrive = Color(red: 0.0, green: 0.47, blue: 0.83)
    static let oneDriveSky = Color(red: 0.31, green: 0.65, blue: 0.95)
}

/// Le nuage OneDrive avec ses flèches de synchronisation.
struct CloudIcon: View {
    var size: CGFloat = 54
    var body: some View {
        Image(systemName: "cloud.fill")
            .font(.system(size: size))
            .foregroundStyle(LinearGradient(colors: [.oneDriveSky, .oneDrive], startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(y: size * 0.06)
            )
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.oneDriveSky.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            Group {
                switch model.screen {
                case .home: HomeView()
                case .working: WorkingView()
                case .report: ReportView()
                case .names: NamesView()
                case .history: HistoryView()
                case .sync: SyncView(monitor: model.monitor)
                case .reset: ResetView()
                case .shortcuts: RaccourcisView()
                }
            }
            .padding(24)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if Demo.actif {
                Label("Mode démonstration : faux exemples, aucune action n'est exécutée", systemImage: "theatermasks")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.22))
            }
        }
        .frame(minWidth: 880, minHeight: 600)
        .onAppear { if let dossier = Demo.captures { Demo.capturer(model, vers: dossier) } }
    }
}

/// Panneau de contenu commun : liste native posée sur une matière translucide.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct Header: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.bold())
            Text(subtitle).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Messages: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if !model.messages.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.messages, id: \.self) { Text($0).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            CloudIcon()
                .frame(width: 110, height: 110)
                .background(Circle().fill(.ultraThinMaterial))
            Text("Réparer OneDrive").font(.largeTitle.bold())
            Text("Vérifie que OneDrive et les bibliothèques SharePoint sont bien synchronisés,\net répare ce qui bloque.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Messages()   // bilan d'une remise à zéro, résultat d'un import
            HStack {
                Button("Historique") { model.openHistory() }.buttonStyle(.bordered)
                Button("Raccourcis") { model.openShortcuts() }.buttonStyle(.bordered)
                Button("Suivre la synchronisation") { model.openSync() }.buttonStyle(.bordered)
                Button("Forcer la synchronisation") { model.forceSync() }.buttonStyle(.bordered)
                Button("Vérifier") { model.verify() }.buttonStyle(.borderedProminent).tint(.oneDrive)
            }
            .controlSize(.large)
        }
    }
}

struct WorkingView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            CloudIcon(size: 40)
            ProgressView().controlSize(.large).tint(.oneDrive)
            Text(model.step).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RowView: View {
    let row: Row
    var symbol: String {
        switch row.state {
        case .ok: return "checkmark.circle"
        case .info: return "info.circle"
        case .working: return "clock"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(row.state == .problem ? Color.primary : row.state == .info ? Color.secondary : Color.oneDrive)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                if !row.detail.isEmpty { Text(row.detail).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }
}

struct ReportView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let problems = model.report.problems
        VStack(spacing: 16) {
            Header(title: problems == 0 ? "Tout est en ordre" : "\(problems) problème(s) trouvé(s)",
                   subtitle: problems == 0 ? "OneDrive et les bibliothèques SharePoint sont synchronisés."
                                           : "Les réparations possibles sont proposées en bas.")
            Panel {
                List {
                    ForEach(model.report.sections) { s in
                        Section(s.title) { ForEach(s.rows) { RowView(row: $0) } }
                    }
                }
            }
            Messages()
            HStack {
                Button("Accueil") { model.screen = .home }.buttonStyle(.bordered)
                Button("Historique") { model.openHistory() }.buttonStyle(.bordered)
                Button("Remise à zéro…") { model.openReset() }.buttonStyle(.bordered)
                    .tint(model.report.resetAdvised ? .red : nil)
                Spacer()
                Button("Forcer la synchronisation") { model.forceSync() }.buttonStyle(.bordered)
                Button("Vérifier à nouveau") { model.verify() }.buttonStyle(.bordered)
                if !model.issues.isEmpty {
                    Button("Noms refusés (\(model.issues.count))") { model.screen = .names }.buttonStyle(.bordered)
                }
                if !model.raccourcisATraiter.isEmpty {
                    Button("Raccourcis (\(model.raccourcisATraiter.count))") { model.messages = []; model.screen = .shortcuts }.buttonStyle(.bordered)
                }
                if !model.report.repairs.isEmpty {
                    Button("Réparer") { model.repair() }.buttonStyle(.borderedProminent).tint(.oneDrive)
                }
            }
            .controlSize(.large)
        }
    }
}

struct NamesView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm: Action?
    enum Action: Identifiable { case rename, aside; var id: Self { self } }

    var body: some View {
        let selected = model.selectedIssues
        VStack(spacing: 16) {
            Header(title: "Noms refusés",
                   subtitle: "Ces éléments ne se synchronisent pas. Cochez ceux à traiter ; vous pouvez modifier le nom proposé.")
            Panel {
                List {
                    ForEach($model.issues) { $issue in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("", isOn: $issue.selected).toggleStyle(.checkbox).labelsHidden()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(issue.display).lineLimit(2).truncationMode(.middle)
                                Text("\(issue.library) · " + issue.reasons.joined(separator: " · "))
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Text("Nouveau nom").foregroundStyle(.secondary)
                                    TextField("Nouveau nom", text: $issue.proposal).textFieldStyle(.roundedBorder)
                                }
                                if !issue.proposalIsValid {
                                    Text(issue.proposal.isEmpty ? "Aucun nom proposé : raccourcissez-le vous-même."
                                                                : "Ce nom serait encore refusé par OneDrive.")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Text("Chaque ancien nom et emplacement est noté dans l'historique : tout peut être annulé.")
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Messages()
            HStack {
                Button("Retour") { model.screen = .report }.buttonStyle(.bordered)
                Button(selected.count == model.issues.count ? "Tout décocher" : "Tout cocher") {
                    let all = selected.count != model.issues.count
                    for i in model.issues.indices { model.issues[i].selected = all }
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("Mettre à l'écart") { confirm = .aside }
                    .buttonStyle(.bordered)
                    .disabled(selected.isEmpty)
                Button("Renommer la sélection") { confirm = .rename }
                    .buttonStyle(.borderedProminent).tint(.oneDrive)
                    .disabled(selected.isEmpty || selected.contains { !$0.proposalIsValid })
            }
            .controlSize(.large)
        }
        .confirmationDialog(confirm == .rename ? "Renommer \(selected.count) élément(s) ?"
                                               : "Mettre \(selected.count) élément(s) à l'écart ?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            presenting: confirm) { action in
            Button(action == .rename ? "Renommer" : "Mettre à l'écart") {
                action == .rename ? model.renameSelected() : model.setAsideSelected()
            }
            Button("Annuler", role: .cancel) {}
        } message: { action in
            Text(action == .rename
                 ? "Les éléments gardent leur place, seul leur nom change."
                 : "Les éléments sont déplacés dans « \(display(Paths.aside)) », hors de OneDrive. Rien n'est supprimé.")
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 16) {
            Header(title: "Historique",
                   subtitle: "Renommages et mises à l'écart qui peuvent être annulés. Le journal complet garde toutes les traces.")
            Panel {
                List {
                    if model.history.isEmpty {
                        Text("Aucune action à annuler.").foregroundStyle(.secondary)
                    }
                    ForEach(model.history) { e in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { model.undoSelection.contains(e.id) },
                                set: { if $0 { model.undoSelection.insert(e.id) } else { model.undoSelection.remove(e.id) } }
                            ))
                            .toggleStyle(.checkbox).labelsHidden()
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(Self.dateFormat.string(from: e.date)).monospacedDigit().foregroundStyle(.secondary)
                                    Text("\(e.action.capitalized) · \(e.library)")
                                }
                                Text("Avant : \(display(e.from))").foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                                Text("Après : \(display(e.to))").foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Messages()
            HStack {
                Button("Retour") { model.screen = model.report.sections.isEmpty ? .home : .report }.buttonStyle(.bordered)
                Button("Ouvrir le journal") { model.openJournal() }.buttonStyle(.bordered)
                Spacer()
                Button("Annuler la sélection") { model.undoSelected() }
                    .buttonStyle(.borderedProminent).tint(.oneDrive)
                    .disabled(model.undoSelection.isEmpty)
            }
            .controlSize(.large)
        }
    }
}


/// Raccourcis cassés ou fragiles : on montre la liste, rien n'est changé sans un clic.
struct RaccourcisView: View {
    @EnvironmentObject var model: AppModel

    func sansCible(_ r: Raccourcis.Item) -> String {
        if let raison = r.raison { return raison }
        switch r.etat {
        case .illisible: return "Pas de réponse de macOS : état inconnu, rien ne sera changé."
        case .archive: return "Mène à une archive qui n'est plus synchronisée."
        case .fragile: return "Fonctionne. Aucune adresse plus stable trouvée."
        default: return "Nouvel emplacement introuvable : montrez-le avec « Choisir… »."
        }
    }

    var body: some View {
        let aTraiter = model.raccourcisATraiter
        let possibles = aTraiter.filter { $0.nouvelle != nil }
        let choisis = possibles.filter(\.selected)
        let sansDoute = possibles.filter { $0.etat != .illisible }
        let toutCoche = !sansDoute.isEmpty && sansDoute.allSatisfy(\.selected)
        VStack(spacing: 16) {
            Header(title: "Raccourcis vers OneDrive",
                   subtitle: aTraiter.isEmpty ? "Alias, liens et favoris du Finder : rien de cassé."
                       : possibles.isEmpty ? "Aucun emplacement retrouvé automatiquement. Vérifiez que OneDrive est connecté, puis « Chercher à nouveau »."
                       : "Cochez ceux à refaire. Ils passeront par le dossier que OneDrive recrée lui-même, pour ne plus casser.")
            Panel {
                List {
                    if aTraiter.isEmpty { Text("Aucun raccourci cassé ou fragile.").foregroundStyle(.secondary) }
                    ForEach($model.raccourcis) { $r in
                        if r.etat != .ok {
                            HStack(alignment: .top, spacing: 10) {
                                // pas de case grisée : sans nouvelle cible, il n'y a rien à cocher
                                if r.nouvelle != nil {
                                    Toggle("Refaire \(r.nom)", isOn: $r.selected).toggleStyle(.checkbox).labelsHidden()
                                } else {
                                    Image(systemName: [.casse, .archive].contains(r.etat) ? "questionmark.circle" : "info.circle")
                                        .foregroundStyle(.secondary).accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(r.etat.rawValue) · \(r.genre.rawValue) · \(r.genre == .favori ? r.chemin : display(r.chemin))")
                                    if !r.cible.isEmpty {
                                        Text("Avant : \(display(r.cible))").foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                                    }
                                    Text(r.nouvelle.map { "Après : \(display($0))" } ?? sansCible(r))
                                        .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                                }
                                if r.parNom {
                                    Spacer()
                                    Text("Retrouvé par son nom, à vérifier").foregroundStyle(.orange)
                                }
                                if [.casse, .archive].contains(r.etat) && r.nouvelle == nil {
                                    Spacer()
                                    Button("Choisir…") { model.chooseTarget(r) }.buttonStyle(.bordered)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            Text("Rien n'est supprimé : chaque ancien raccourci est mis de côté et noté dans l'historique.")
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Messages()
            HStack {
                Button("Retour") { model.screen = model.report.sections.isEmpty ? .home : .report }.buttonStyle(.bordered)
                Button("Chercher à nouveau") { model.openShortcuts() }.buttonStyle(.bordered)
                Button(toutCoche ? "Tout désélectionner" : "Tout sélectionner") { model.selectAllShortcuts(!toutCoche) }
                    .buttonStyle(.bordered)
                    .disabled(sansDoute.isEmpty)
                Spacer()
                Button("Refaire la sélection (\(choisis.count))") { model.repairShortcuts() }
                    .buttonStyle(.borderedProminent).tint(.oneDrive)
                    .disabled(choisis.isEmpty)
            }
            .controlSize(.large)
        }
    }
}

/// Remise à zéro : on montre ce qui sera sauvegardé et où, puis on demande confirmation.
struct ResetView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm = false

    var body: some View {
        let p = model.plan
        let go = Sauvegarde.go
        VStack(spacing: 16) {
            Header(title: "Remise à zéro de OneDrive",
                   subtitle: "Le dernier recours quand les réparations ne suffisent pas. Vos fichiers sont sauvegardés avant.")
            Panel {
                List {
                    Section("Ce qui va se passer") {
                        Text("1. Copie des fichiers présents sur ce Mac, puis vérification de chaque copie.")
                        Text("2. Effacement de la configuration de OneDrive (rien n'est effacé si la copie a échoué).")
                        Text("3. Installation de la version choisie ci-dessous, puis relance de OneDrive : il faudra se reconnecter avec le compte pro.")
                        Text("4. « Vérifier » puis « Réparer » remettent les bibliothèques SharePoint, et « Raccourcis » refait les alias.")
                    }
                    Section("Version de OneDrive à remettre ensuite") {
                        Picker("", selection: $model.choix) {
                            Text("Garder la version installée (\(OneDrive.version))").tag(Installation.Choix.garder)
                            Text("Ancienne version \(Installation.ancienne), mises à jour bloquées").tag(Installation.Choix.ancienne)
                            Text("Dernière version de Microsoft, mises à jour actives").tag(Installation.Choix.derniere)
                        }
                        .pickerStyle(.radioGroup).labelsHidden()
                        switch model.choix {
                        case .garder: EmptyView()
                        case .ancienne:
                            Text("Sans le nouveau moteur de synchronisation : les bibliothèques partagées restent dans un seul dossier. L'installateur (400 Mo) sera téléchargé depuis la réserve du projet. macOS demandera le mot de passe administrateur.")
                                .foregroundStyle(.secondary)
                        case .derniere:
                            Text("Téléchargée chez Microsoft (400 Mo environ). macOS demandera le mot de passe administrateur.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section("À sauvegarder") {
                        Text("\(p.mesure.fichiers.count) fichier(s) sur le Mac : \(go(p.mesure.octets))")
                        Text("\(p.mesure.enLigne.count) élément(s) seulement dans le cloud : non copiés, ils restent en ligne (inventaire gardé).")
                            .foregroundStyle(.secondary)
                    }
                    Section("Où") {
                        if let d = p.destination {
                            Label(d == Paths.home ? "Sur ce Mac, dans votre dossier personnel" : "Sur « \((d as NSString).lastPathComponent) »",
                                  systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Pas assez de place sur ce Mac : \(go(p.libreMac)) libres, il faut \(go(p.besoin + Sauvegarde.reserveMac)) (en gardant 10 Go pour macOS).",
                                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("Branchez un disque dur externe ou connectez un lecteur réseau avec au moins \(go(p.besoin)) libres, puis choisissez-le.")
                        }
                    }
                }
            }
            Messages()
            HStack {
                Button("Annuler") { model.screen = model.report.sections.isEmpty ? .home : .report }.buttonStyle(.bordered)
                Spacer()
                Button(p.destination == nil ? "Choisir le disque…" : "Choisir un autre disque…") { model.chooseDisk() }
                    .buttonStyle(.bordered)
                Button("Sauvegarder puis remettre à zéro") { confirm = true }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(p.destination == nil)
            }
            .controlSize(.large)
        }
        .confirmationDialog("Sauvegarder puis remettre OneDrive à zéro ?", isPresented: $confirm) {
            Button("Sauvegarder puis remettre à zéro", role: .destructive) { model.runReset() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("\(go(p.mesure.octets)) seront copiés, puis la configuration de OneDrive sera effacée. Il faudra ensuite se reconnecter.")
        }
    }
}
