import SwiftUI
import EventKit

@main struct Walter: App {
    var body: some Scene { WindowGroup { Shopping().preferredColorScheme(.light) } }
}

@MainActor final class Groceries: ObservableObject {
    let store = EKEventStore()
    @Published var lists: [EKCalendar] = []
    @Published var items: [EKReminder] = []
    @Published var problem = ""
    @Published var loading = false
    @Published var selected = UserDefaults.standard.string(forKey: "list") ?? ""
    var generation = 0
    var list: EKCalendar? { lists.first { $0.calendarIdentifier == selected } }
    func choose(_ id: String) {
        selected = id
        UserDefaults.standard.set(id, forKey: "list")
        items = []
        refresh()
    }
    func refresh() {
        generation += 1
        let token = generation
        loading = false
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            lists = []; items = []; return
        }
        lists = store.calendars(for: .reminder).filter { $0.allowsContentModifications }
        guard let list else { items = []; return }
        loading = true
        store.fetchReminders(matching: store.predicateForReminders(in: [list])) { result in
            Task { @MainActor in
                guard token == self.generation else { return }
                self.loading = false
                guard let result else { self.problem = "Не удалось обновить список"; return }
                self.items = result.sorted {
                    if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
                    return ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
                }
            }
        }
    }
    func save(_ item: EKReminder) -> Bool {
        do { try store.save(item, commit: true); refresh(); return true }
        catch { store.rollback(); problem = error.localizedDescription; refresh(); return false }
    }
}

struct AppleFace: View {
    let color: Color
    let happy: Bool
    var body: some View {
        ZStack {
            Image(systemName: "leaf.fill").font(.title3).foregroundStyle(.green).offset(x: 7, y: -30)
            ForEach([-1,1], id: \.self) { side in
                Ellipse().fill(color).frame(width: 43, height: 52).offset(x: CGFloat(side)*10)
                Circle().fill(.black).frame(width: 5).offset(x: CGFloat(side)*9, y: -4).zIndex(1)
            }
            Path { p in
                p.move(to: CGPoint(x: 25, y: 34))
                p.addQuadCurve(to: CGPoint(x: 39, y: 34), control: CGPoint(x: 32, y: happy ? 48 : 34))
            }.stroke(.black, lineWidth: 2.4).zIndex(2)
        }.frame(width: 64, height: 52)
    }
}

struct Shopping: View {
    @StateObject private var data = Groceries()
    @State private var draft = ""
    @Environment(\.scenePhase) private var phase
    private var remaining: Int { data.items.filter { !$0.isCompleted }.count }
    private var done: Bool { !data.items.isEmpty && remaining == 0 }
    var body: some View {
        VStack(spacing: 14) {
            Text("Домой, Волтер!").font(.system(.largeTitle, design: .rounded, weight: .bold))
            HStack(alignment: .bottom, spacing: 0) {
                AppleFace(color: .red.opacity(0.8), happy: done)
                AppleFace(color: .yellow, happy: done).scaleEffect(0.68, anchor: .bottom)
                AppleFace(color: .green.opacity(0.75), happy: done)
            }.padding(.top, 12).animation(.spring, value: done).accessibilityHidden(true)
            if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
                Text("Для общих покупок разреши доступ к Напоминаниям. Приложение читает покупки из выбранного списка.")
                if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
                    Button("Разрешить доступ") {
                        Task { do { _ = try await data.store.requestFullAccessToReminders(); data.refresh() }
                            catch { data.problem = error.localizedDescription } }
                    }.buttonStyle(.borderedProminent)
                } else { Link("Открыть настройки", destination: URL(string: UIApplication.openSettingsURLString)!) }
            } else {
                Menu {
                    ForEach(data.lists, id: \.calendarIdentifier) { list in
                        Button(list.title + " · " + list.source.title) { draft = ""; data.choose(list.calendarIdentifier) }
                    }
                } label: { Label(data.list?.title ?? "Выбрать список", systemImage: "list.bullet.circle") }
                if data.list == nil {
                    Text("Создайте список iCloud в Напоминаниях и поделитесь им с семьёй. Примите приглашение и выберите этот список на обоих iPhone.")
                } else {
                    Text(done ? "Всё куплено! Домой!" : "Осталось купить: " + String(remaining)).font(.headline)
                    HStack {
                        TextField("Что купить?", text: $draft).onSubmit(add).submitLabel(.done)
                        Button(action: add) { Image(systemName: "plus.circle.fill").font(.title) }.accessibilityLabel("Добавить")
                    }.padding().background(.white, in: RoundedRectangle(cornerRadius: 18))
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(data.items, id: \.calendarItemIdentifier) { item in
                                Button {
                                    item.isCompleted.toggle(); _ = data.save(item)
                                } label: {
                                    HStack {
                                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.title2)
                                        Text(item.title ?? "").strikethrough(item.isCompleted).foregroundStyle(.primary)
                                        Spacer()
                                    }.padding().background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
                                }.accessibilityValue(item.isCompleted ? "Куплено" : "Купить")
                            }
                        }
                    }.refreshable { data.refresh() }
                }
                if data.loading { ProgressView() }
            }
            Spacer(minLength: 0)
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 1, green: 0.966, blue: 0.895).ignoresSafeArea())
        .tint(Color(red: 0.1, green: 0.43, blue: 0.26)).multilineTextAlignment(.center)
        .onAppear { data.refresh() }
        .onChange(of: phase) { _, value in if value == .active { data.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in data.refresh() }
        .alert("Покупки", isPresented: Binding(get: { !data.problem.isEmpty }, set: { if !$0 { data.problem = "" } })) { Button("ОК") {} } message: { Text(data.problem) }
    }
    private func add() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let list = data.list else { return }
        let item = EKReminder(eventStore: data.store)
        item.calendar = list; item.title = title
        if data.save(item) { draft = "" }
    }
}
