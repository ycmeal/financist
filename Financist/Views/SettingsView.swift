import SwiftUI

/// Настройки — шторкой из шестерёнки вверху вкладок. Семь разделов в три группы; у каждого под названием
/// видно, что в нём сейчас стоит, — не надо заходить, чтобы проверить.
struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TextSize.storageKey) private var textSize: TextSize = .auto

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section("Главное") {
                    NavigationLink { MoneySettingsView() } label: {
                        SettingsRow("Деньги", subtitle: moneyState, symbol: "dollarsign.circle.fill", color: "green")
                    }
                    NavigationLink { CategoriesView() } label: {
                        SettingsRow("Категории", subtitle: categoriesState, symbol: "square.grid.2x2.fill", color: "teal")
                    }
                    NavigationLink { RemindersSettingsView() } label: {
                        SettingsRow("Напоминания", subtitle: remindersState, symbol: "bell.fill", color: "red")
                    }
                }

                Section("Удобство") {
                    NavigationLink { AppearanceSettingsView() } label: {
                        SettingsRow("Внешний вид", subtitle: "\(store.palette.title) · \(textSizeState)",
                                    symbol: "paintpalette.fill", color: "orange")
                    }
                    NavigationLink { QuickInputView() } label: {
                        SettingsRow("Быстрый ввод", subtitle: "Виджет, кнопка действия, два касания по крышке",
                                    symbol: "bolt.fill", color: "purple")
                    }
                }

                Section {
                    NavigationLink { ProtectionSettingsView() } label: {
                        SettingsRow("Защита", subtitle: store.lockEnabled ? "Вход по \(DeviceAuth.biometryName) включён" : "Без замка на входе",
                                    symbol: "faceid", color: "green")
                    }
                    NavigationLink { DataSettingsView() } label: {
                        SettingsRow("Данные и перенос", subtitle: transferState, symbol: "iphone.and.arrow.forward",
                                    color: "blue", warning: transferFileIsOld)
                    }
                } header: {
                    Text("Безопасность")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Всё хранится только на этом iPhone и зашифровано. В интернет Financist выходит только за курсами валют.")
                        Text("Financist \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    }
                }
            }
            .warmListBackground()
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            // Файл переноса, открытый отсюда (или пришедший по AirDrop, пока открыты настройки).
            .sheet(item: $store.pendingRestore) { RestoreView(data: $0.data) }
            .saveProblemAlert(when: store.pendingRestore == nil)
        }
        .appTextSize()
    }

    // MARK: Что сейчас стоит

    /// «Итоги в лирах · лимит 45 000 ₺».
    private var moneyState: String {
        var parts = ["Итоги в \(store.displayCurrency.code)"]
        if let limit = store.monthlyLimit { parts.append("лимит \(limit.currency.format(limit.amount))") }
        return parts.joined(separator: " · ")
    }

    private var categoriesState: String {
        let spend = store.vault.categories.count
        let income = store.vault.incomeSources.count
        return "\(spend) для трат · \(income) для доходов"
    }

    private var remindersState: String {
        var parts: [String] = []
        parts.append(store.eveningReminder ? "Вечером в \(RuDate.time(store.eveningTime))" : "Вечером — выключено")
        let regular = store.vault.recurring.count
        if regular > 0 { parts.append(Fmt.count(regular, "регулярный платёж", "регулярных платежа", "регулярных платежей")) }
        return parts.joined(separator: " · ")
    }

    private var textSizeState: String {
        switch textSize {
        case .auto: "текст как в iPhone"
        case .normal: "обычный текст"
        case .large: "крупный текст"
        }
    }

    private var transferState: String {
        guard let last = store.vault.lastTransferFileAt else { return "Файл переноса ещё не сохраняли" }
        return "Файл переноса — \(RuDate.dayTitle(last).lowercased())"
    }

    /// Мягкая подсказка: трат уже много, а файла переноса нет больше месяца.
    private var transferFileIsOld: Bool {
        guard store.vault.expenses.count >= 20 else { return false }
        guard let last = store.vault.lastTransferFileAt else { return true }
        return Date.now.timeIntervalSince(last) > 30 * 86_400
    }
}

/// Строка раздела: цветной значок, название и одной-двумя строками — что в нём сейчас стоит.
struct SettingsRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: String
    var warning = false

    init(_ title: String, subtitle: String, symbol: String, color: String, warning: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.color = color
        self.warning = warning
    }

    var body: some View {
        HStack(spacing: 14) {
            CategoryIcon(category: ExpenseCategory(name: title, symbol: symbol, colorName: color))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.semibold)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(warning ? Color.orange : Color.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Деньги

struct MoneySettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker(selection: $store.displayCurrency) {
                    ForEach(Currency.allCases) { Text("\($0.flag) \($0.code)").tag($0) }
                } label: {
                    SettingsLabel("Валюта итогов", symbol: "dollarsign.circle.fill", color: "green")
                }
            } footer: {
                Text("В ней показываются все итоги и графики. Её же можно сменить кнопкой вверху любой вкладки.")
            }

            Section {
                NavigationLink { LimitView() } label: {
                    LabeledContent {
                        Text(store.monthlyLimit.map { $0.currency.format($0.amount) } ?? "Нет")
                    } label: {
                        SettingsLabel("Лимит на месяц", symbol: "gauge.with.needle.fill", color: "orange")
                    }
                }
            } footer: {
                Text("Сколько можно потратить за месяц. На «Тратах» появится полоска: сколько уже потрачено и сколько осталось.")
            }

            Section {
                NavigationLink { RatesView() } label: {
                    SettingsLabel("Курсы валют", symbol: "arrow.left.arrow.right", color: "blue")
                }
            } footer: {
                Text("Обновляются сами каждый день. Можно задать свой курс — например, курс обменника.")
            }
        }
        .warmListBackground()
        .navigationTitle("Деньги")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Напоминания

struct RemindersSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle(isOn: reminderBinding) {
                    SettingsLabel("Напомнить вечером", symbol: "bell.fill", color: "red")
                }
                if store.eveningReminder {
                    DatePicker("Во сколько", selection: $store.eveningTime,
                               in: reminderRange, displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text("Вечером iPhone звякнет монетками, пошутит и спросит, всё ли записано. Не позже 21:00, без сумм в тексте.")
            }

            Section {
                NavigationLink { RecurringListView() } label: {
                    LabeledContent {
                        Text("\(store.vault.recurring.count)")
                    } label: {
                        SettingsLabel("Регулярные платежи", symbol: "repeat", color: "indigo")
                    }
                }
            } footer: {
                Text("Аренда, связь: в нужный день на «Тратах» появится «Пора оплатить», а iPhone напомнит — без сумм.")
            }
        }
        .warmListBackground()
        .navigationTitle("Напоминания")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// С 17:00 до 21:00 — позже напоминать не будем.
    private var reminderRange: ClosedRange<Date> {
        let calendar = Calendar.current
        let from = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: .now) ?? .now
        let to = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: .now) ?? .now
        return from...to
    }

    private var reminderBinding: Binding<Bool> {
        Binding(
            get: { store.eveningReminder },
            set: { enable in
                Task { @MainActor in
                    if enable { guard await Reminders.requestPermission() else { return } }
                    store.eveningReminder = enable
                    if enable { CoinSound.play() }
                }
            }
        )
    }
}

// MARK: - Внешний вид

struct AppearanceSettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(TextSize.storageKey) private var textSize: TextSize = .auto

    var body: some View {
        Form {
            Section {
                Picker("Размер текста", selection: $textSize) {
                    ForEach(TextSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Размер текста")
            } footer: {
                Text("Крупный — примерно на 20% больше обычного. «Как в iPhone» включает крупный, если в iPhone выбран шрифт крупнее обычного. Дальше текст не растёт: так ничего не съезжает.")
            }

            Section("Оформление") {
                PaletteList()
            }
        }
        .warmListBackground()
        .navigationTitle("Внешний вид")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Защита

struct ProtectionSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Toggle(isOn: lockBinding) {
                    SettingsLabel("Вход по \(DeviceAuth.biometryName)", symbol: "faceid", color: "green")
                }
                .disabled(!DeviceAuth.isAvailable)
            } footer: {
                Text("Тогда открыть Financist сможете только вы — даже если телефон разблокирован. В переключателе приложений траты скрыты всегда.")
            }

            Section {
                NavigationLink { PrivacyPolicyView() } label: {
                    SettingsLabel("Конфиденциальность", symbol: "hand.raised.fill", color: "blue")
                }
            } footer: {
                Text("Файл переноса, таблица для Excel и «Удалить все данные» всегда просят \(DeviceAuth.checkName), даже без замка на входе.")
            }
        }
        .warmListBackground()
        .navigationTitle("Защита")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var lockBinding: Binding<Bool> {
        Binding(
            get: { store.lockEnabled },
            set: { enable in
                Task { @MainActor in
                    // Подтверждаем личность и при включении, и при выключении.
                    let what = "вход по \(DeviceAuth.biometryName)"
                    if await DeviceAuth.authenticate(reason: enable ? "Включить \(what)" : "Выключить \(what)") {
                        store.lockEnabled = enable
                    }
                }
            }
        )
    }
}

// MARK: - Данные и перенос

/// Всё, что касается самих данных: перенос, копии, удалённые, таблица и «Удалить все данные».
/// Файл переноса, таблица и удаление — только после Face ID или код-пароля, даже без замка на входе.
struct DataSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var shareFile: ShareFile?
    @State private var confirmWipe = false
    @State private var confirmWipeAgain = false

    var body: some View {
        Form {
            Section {
                NavigationLink { TransferView() } label: {
                    SettingsRow("Перенос на новый iPhone", subtitle: transferState,
                                symbol: "iphone.and.arrow.forward", color: "blue")
                }
            } footer: {
                Text("Один файл со всеми тратами и доходами, зашифрованный вашим паролем. Сохраняйте раз в месяц.")
            }

            Section {
                NavigationLink { SafetyCopiesView() } label: {
                    SettingsRow("Копии на этом iPhone", subtitle: "Каждый день, неделю и перед обновлением",
                                symbol: "clock.arrow.circlepath", color: "gray")
                }
                if !store.vault.trash.isEmpty {
                    NavigationLink { TrashView() } label: {
                        SettingsRow("Недавно удалённые",
                                    subtitle: "\(Fmt.count(store.vault.trash.count, "трата", "траты", "трат")) · хранятся 30 дней",
                                    symbol: "trash.fill", color: "gray")
                    }
                }
            } footer: {
                Text("«Вернуть» из копии только добавляет траты, ничего не удаляет.")
            }

            Section {
                Button(action: exportTable) {
                    Label("Таблица для Excel", systemImage: "tablecells")
                }
                .disabled(store.vault.expenses.isEmpty)
            } footer: {
                Text("Таблица не зашифрована — делитесь ей осторожно. Перед сохранением спросит \(DeviceAuth.checkName).")
            }

            Section {
                Button("Удалить все данные", role: .destructive) { confirmWipe = true }
            } footer: {
                Text("Сотрёт траты, доходы, все копии на телефоне и ключ шифрования. Спросит дважды и попросит \(DeviceAuth.checkName).")
            }
        }
        .warmListBackground()
        .navigationTitle("Данные и перенос")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url]) { _ in }
                .presentationDetents([.medium, .large])
        }
        // Временные файлы здесь при открытии не удаляем: с «Переноса» сюда возвращаются, пока файл переноса
        // ещё уходит по AirDrop. Старую таблицу убирает следующая выгрузка (и запуск приложения).
        // Два шага и Face ID, чтобы не стереть всё случайным касанием или чужой рукой.
        .confirmationDialog("Удалить все траты и категории?", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) { confirmWipeAgain = true }
        } message: {
            Text("Удалятся и все копии на этом iPhone.")
        }
        .alert("Точно удалить всё?", isPresented: $confirmWipeAgain) {
            Button("Удалить навсегда", role: .destructive) { wipe() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Это нельзя отменить. Вернуть траты можно будет только из файла переноса.")
        }
    }

    private var transferState: String {
        guard let last = store.vault.lastTransferFileAt else { return "Ещё ни разу не сохраняли" }
        return "Последний раз — \(RuDate.dayTitle(last).lowercased())"
    }

    /// Таблица не зашифрована — сначала Face ID или код-пароль.
    private func exportTable() {
        Task { @MainActor in
            guard await DeviceAuth.authenticate(reason: "Сохранить таблицу трат") else { return }
            ShareFile.cleanUp()
            shareFile = ShareFile.write(store.csv(), name: "Financist \(Date.now.formatted(.iso8601.year().month().day())).csv")
        }
    }

    private func wipe() {
        Task { @MainActor in
            guard await DeviceAuth.authenticate(reason: "Удалить все данные Financist") else { return }
            store.resetAll()
        }
    }
}

// MARK: - Общее

/// Пункт настроек с цветным значком, как в «Настройках» iOS.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: String

    init(_ title: String, symbol: String, color: String) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            CategoryIcon(category: ExpenseCategory(name: title, symbol: symbol, colorName: color))
        }
    }
}

/// Пошаговая инструкция: номер в кружке и текст.
struct StepRow: View {
    let number: Int
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
        }
        .padding(.vertical, 2)
    }
}

/// Палитры: кружки светлого и тёмного варианта, название, галочка.
struct PaletteList: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ForEach(Palette.allCases) { palette in
            Button {
                withAnimation(.snappy) { store.palette = palette }
            } label: {
                HStack(spacing: 12) {
                    HStack(spacing: -8) {
                        Circle().fill(palette.accent)
                        Circle().fill(palette.background)
                            .environment(\.colorScheme, .light)
                    }
                    .frame(width: 44, height: 26)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(palette.title)
                        Text(palette.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if palette == store.palette {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                            .fontWeight(.semibold)
                    }
                }
            }
            .tint(Color.primary)
            .accessibilityAddTraits(palette == store.palette ? .isSelected : [])
        }
    }
}
