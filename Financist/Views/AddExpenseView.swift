import SwiftUI

/// Новая трата на весь экран, по шагам:
/// 1. Сколько — крупная сумма на своей клавиатуре, сзади подсветка цветов валюты.
///    Тут же «Вчера» или другой день и недавние траты: одно касание — и всё заполнено.
/// 2. На что — знакомое место само выбирает категорию: «Migros» → «Продукты».
/// 3. Только для «Подписки»: пробный период (iPhone напомнит до списания) или уже оплачено.
struct AddExpenseView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int { case amount, details, subscription }

    private let template: Expense?
    private let presetDate: Date?

    @State private var step: Step
    @State private var input: AmountInput
    /// Сумма подставлена (повтор, недавняя трата, чек) и выделена: первая же цифра набирает новую.
    @State private var amountPrefilled: Bool
    @State private var currency: Currency
    @State private var date: Date
    @State private var note: String
    @State private var categoryID: UUID?
    @State private var categoryTouched: Bool
    /// Категорию подобрало знакомое место, а не человек.
    @State private var autoPicked = false
    /// Пробная подписка: спишут позже, iPhone напомнит заранее.
    @State private var isTrial: Bool
    /// Картой или наличными: как платили в прошлый раз, а в знакомом месте — как платили там.
    @State private var payment: PaymentMethod
    @State private var paymentTouched = false
    @State private var chargeDate = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: .now)) ?? .now
    @State private var remindDays = Trial.defaultReminder
    @State private var suggestions: [Suggestion] = []
    @State private var templates: [Expense] = []
    @State private var confirmClearRecents = false
    @State private var orderedCategories: [ExpenseCategory] = []
    @State private var showingAllCategories = false
    @State private var isSetUp = false
    @State private var pickingDay = false
    @State private var isScanning = false
    @State private var scanStatus: String?
    @State private var newCategory: ExpenseCategory?
    @State private var showCancelHelp = false
    @FocusState private var noteFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 64

    /// `template` — повтор прошлой траты: всё заполнено, дата — сейчас. `presetDate` — день из календаря.
    init(template: Expense? = nil, presetDate: Date? = nil) {
        self.template = template
        self.presetDate = presetDate
        // Повтор открывается сразу на «На что?» с кнопкой «Сохранить»; сумму можно поменять, нажав на неё.
        _step = State(initialValue: template == nil ? .amount : .details)
        _input = State(initialValue: template.map { AmountInput(amount: $0.amount, fractionDigits: $0.currency.fractionDigits) }
            ?? AmountInput())
        _amountPrefilled = State(initialValue: template != nil)
        _currency = State(initialValue: template?.currency ?? .lira)
        _date = State(initialValue: presetDate.map(Self.keepingTime) ?? .now)
        _note = State(initialValue: template?.note ?? "")
        _categoryID = State(initialValue: template?.categoryID)
        _categoryTouched = State(initialValue: template != nil)
        // Повтор и запись на день из календаря — это уже оплаченное, не пробный период.
        _isTrial = State(initialValue: template == nil && presetDate == nil)
        _payment = State(initialValue: template?.payment ?? .card)
    }

    private var subscriptionSelected: Bool {
        guard let categoryID else { return false }
        return store.category(for: categoryID).isSubscription
    }

    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Как запишется: знакомое место — привычным написанием («мигрос» → «Migros»).
    private var savedNote: String { SuggestionEngine.canonical(note, in: suggestions) }

    var body: some View {
        // Шаги стоят в ряд и листаются целиком, а подсветка остаётся на месте.
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                page(.amount, geo.size) { amountPage }
                page(.details, geo.size) { detailsPage }
                if subscriptionSelected {
                    page(.subscription, geo.size) { subscriptionPage }
                }
            }
            .offset(x: -CGFloat(step.rawValue) * geo.size.width)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: step)
        }
        // Тот же закреплённый размер текста, что во всём приложении, — и на весь экран ввода.
        .appTextSize()
        .background { CurrencyGlow(currency: currency) }
        .onAppear(perform: setUp)
        .onChange(of: step) { _, now in
            // Для VoiceOver новый шаг — новый экран.
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            guard now == .details, note.isEmpty else { return }
            // Клавиатура — когда шаг уже на месте, чтобы переход не дёргался.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                if step == .details { noteFocused = true }
            }
        }
        .onChange(of: note) { _, newValue in
            let known = SuggestionEngine.exact(newValue, in: suggestions)
            // В знакомом месте платим так же, как в прошлый раз, — если способ оплаты не меняли сами.
            if !paymentTouched, let paid = known?.payment { payment = paid }
            // Знакомое место (как его ни напиши) — сразу его категория, если её не выбирали вручную.
            // Незнакомое — по словам в названии: «Kasap Ali» — «Продукты», «Nur Eczanesi» — «Здоровье».
            guard !categoryTouched else { return }
            if let known {
                pickAutomatically(known.categoryID)
            } else if let guessed = SuggestionEngine.guessCategory(newValue, in: orderedCategories) {
                pickAutomatically(guessed.id)
            } else if autoPicked && newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                categoryID = nil
                autoPicked = false
            }
        }
        .sheet(isPresented: $pickingDay) {
            DaySheet(day: date) { date = Self.keepingTime($0) }
        }
        .sheet(item: $newCategory) { category in
            CategoryEditView(category: category) { saved in
                orderedCategories.insert(saved, at: 0)
                pick(saved)
            }
        }
        .sheet(isPresented: $showCancelHelp) { CancelSubscriptionHelpView() }
        .sheet(isPresented: $showingAllCategories) {
            NavigationStack {
                ScrollView {
                    CategoryGrid(categories: orderedCategories, selection: categoryID) { category in
                        pick(category)
                        showingAllCategories = false
                    } onAdd: {
                        showingAllCategories = false
                        // Новый лист — когда этот уже закрылся.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            newCategory = ExpenseCategory(name: "", symbol: "star.fill", colorName: "orange")
                        }
                    }
                    .padding()
                }
                .navigationTitle("Категория")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { showingAllCategories = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $isScanning) {
            CameraPicker { image in
                isScanning = false
                if let image { Task { await readReceipt(image) } }
            }
            .ignoresSafeArea()
        }
        .sensoryFeedback(.selection, trigger: categoryID)
        .sensoryFeedback(.selection, trigger: currency)
    }

    private func page(_ which: Step, _ size: CGSize, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(step != which)
            .allowsHitTesting(step == which)
    }

    // MARK: 1. Сколько

    private var amountPage: some View {
        VStack(spacing: 0) {
            HStack {
                RoundButton(systemImage: "xmark", label: "Закрыть") { dismiss() }
                Spacer(minLength: 8)
                currencyMenu
                Spacer(minLength: 8)
                RoundButton(systemImage: "doc.text.viewfinder", label: "Сканировать чек") { isScanning = true }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer(minLength: 12)
            amountDisplay
            amountCaption
                .padding(.top, 4)
            if let scanStatus {
                Label(scanStatus, systemImage: "doc.text.viewfinder")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            Spacer(minLength: 12)

            // Недавние и две половинки — «чем платили» и день — одной плотной группой над клавишами,
            // чтобы сумме наверху было просторно.
            VStack(spacing: 8) {
                if !templates.isEmpty {
                    recentStrip
                        .transition(.opacity)
                }
                HStack(spacing: 8) {
                    PaymentSwitch(selection: Binding(get: { payment }, set: { payment = $0; paymentTouched = true }))
                    DaySwitch(date: date, onPick: { date = Self.keepingTime($0) }, onCalendar: { pickingDay = true })
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 12)
            Keypad(commaEnabled: currency.fractionDigits > 0) { press($0) }
                .padding(.horizontal)
            mainButton("Далее", enabled: input.value != nil) { go(.details) }
                .padding(.top, 12)
        }
        // Как плитки на «Тратах»: шрифт растёт до «очень крупного» и дальше нет — сумма, плашки и клавиши
        // и так крупные, а иначе они разъезжаются и выталкивают «Далее» с экрана.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.selection, trigger: input)
    }

    /// «1 250,5 ₺» — крупно; знак валюты помельче.
    private var amountDisplay: some View {
        // Не крупнее, чем при шрифте «очень крупный» — как и всё на этом шаге (см. amountPage).
        let size = min(amountSize, 68)
        return (Text(input.display)
            .foregroundStyle(input.isEmpty ? Color.secondary : Color.primary)
         + Text("\u{00A0}" + currency.symbol)
            .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.secondary))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.2), value: input)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(amountPrefilled ? palette.accent.opacity(0.2) : Color.clear, in: .rect(cornerRadius: 16))
            .padding(.horizontal)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Сумма")
            .accessibilityValue(input.value.map { currency.format($0) } ?? "не введена")
    }

    /// Под суммой: пересчёт в валюту итогов или подсказка, что вводить.
    private var amountCaption: some View {
        let display = store.displayCurrency
        return Group {
            if let value = input.value, display != currency {
                Text("≈ " + display.format(converted(value, to: display).rounded(scale: 2)))
                    .monospacedDigit()
            } else if input.isEmpty {
                Text("Сколько потратили?")
            } else {
                Text(" ").accessibilityHidden(true)
            }
        }
        .font(.title3)
        .foregroundStyle(.secondary)
    }

    /// Валюта над суммой: по нажатию — список, недавние сверху.
    private var currencyMenu: some View {
        Menu {
            Section("Недавние") {
                ForEach(currencyChoices) { currencyItem($0) }
            }
            Section("Все валюты") {
                ForEach(Currency.allCases.filter { !currencyChoices.contains($0) }) { currencyItem($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(currency.flag) \(currency.code)")
                    .fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(Color.primary)
        .accessibilityLabel("Валюта: \(currency.name)")
    }

    private func currencyItem(_ cur: Currency) -> some View {
        Button {
            currency = cur
            // У сума копеек нет — лишние знаки после запятой уходят.
            input.fit(fractionDigits: cur.fractionDigits)
        } label: {
            if cur == currency {
                Label("\(cur.flag) \(cur.code) — \(cur.name)", systemImage: "checkmark")
            } else {
                Text("\(cur.flag) \(cur.code) — \(cur.name)")
            }
        }
    }

    /// Последние валюты + текущая, без повторов.
    private var currencyChoices: [Currency] {
        var list = store.quickCurrencies
        if !list.contains(currency) { list.insert(currency, at: 0) }
        return list
    }

    /// Недавние разные траты: нажали — подставились место и категория (и сумма, если её ещё нет).
    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Крестик слева — убрать все недавние; одну — долгим нажатием на неё.
            HStack(spacing: 6) {
                Button { confirmClearRecents = true } label: {
                    Image(systemName: "xmark")
                        .contentShape(.rect.inset(by: -12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать все недавние")
                Text("Недавние")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .confirmationDialog("Убрать все недавние?", isPresented: $confirmClearRecents, titleVisibility: .visible) {
                Button("Убрать", role: .destructive) {
                    store.hideAllRecents()
                    withAnimation(.snappy) { templates = store.recentTemplates }
                }
            } message: {
                Text("Траты останутся. Место снова появится здесь, когда запишете там новую трату.")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(templates.prefix(5))) { recentChip($0) }
                }
                .padding(.horizontal)
            }
        }
    }

    private func recentChip(_ expense: Expense) -> some View {
        let category = store.category(for: expense.categoryID)
        return Button { useRecent(expense) } label: {
            HStack(spacing: 6) {
                Image(systemName: category.symbol)
                    .foregroundStyle(category.color)
                Text(expense.note)
                if input.isEmpty {
                    Text(expense.currency.format(expense.amount))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(Color(.secondarySystemBackground), in: .capsule)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Убрать из недавних", systemImage: "eye.slash", role: .destructive) { hideRecent(expense) }
        }
        .accessibilityHint(input.isEmpty ? "Заполнить, как в прошлый раз" : "Подставить место и категорию")
        .accessibilityAction(named: "Убрать из недавних") { hideRecent(expense) }
    }

    /// Сама трата остаётся; снова появится в «Недавних», когда там же будет новая.
    private func hideRecent(_ expense: Expense) {
        store.hideRecent(expense)
        withAnimation(.snappy) { templates = store.recentTemplates }
    }

    // MARK: 2. На что

    private var detailsPage: some View {
        VStack(spacing: 0) {
            stepBar(back: .amount, showDay: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("На что?")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    noteField
                    // «Запишу как «Migros»» — только если правда по-другому, а не одной заглавной буквой.
                    if !trimmedNote.isEmpty && SuggestionEngine.normalize(savedNote) != SuggestionEngine.normalize(trimmedNote) {
                        Text("Запишу как «\(savedNote)»")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    categoryRow
                    if noteFocused {
                        suggestionList
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            mainButton(categoryID == nil ? "Выберите категорию" : subscriptionSelected ? "Далее" : "Сохранить",
                       enabled: categoryID != nil) {
                if subscriptionSelected { go(.subscription) } else { save() }
            }
            .padding(.top, 8)
        }
    }

    private var noteField: some View {
        HStack(spacing: 8) {
            TextField("Migros, аптека, такси…", text: $note)
                .font(.title2)
                .focused($noteFocused)
                .submitLabel(.done)
                .onSubmit { noteFocused = false }
                .autocorrectionDisabled()
            if !note.isEmpty {
                Button {
                    note = ""
                    noteFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }

    /// Пока пусто — частые места; по мере ввода — похожие. Нажали — подставилась и категория.
    @ViewBuilder
    private var suggestionList: some View {
        let items = SuggestionEngine.match(note, in: suggestions, near: currency)
        if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(items) { suggestion in
                    let category = store.category(for: suggestion.categoryID)
                    Button { apply(suggestion) } label: {
                        HStack(spacing: 12) {
                            CategoryIcon(category: category)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(suggestion.note)
                                Text(category.name)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if suggestion.id != items.last?.id {
                        Divider().padding(.leading, 58)
                    }
                }
            }
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        }
    }

    /// Категории одной строкой прямо под полем — без прокрутки вниз даже при крупном шрифте.
    /// Выбранная — первой и закрашена; остальные — по частоте; все — по «Ещё».
    private var categoryRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chipCategories) { category in
                            CategoryChip(category: category, selected: category.id == categoryID) { pick(category) }
                                .id(category.id)
                        }
                        Button { showingAllCategories = true } label: {
                            Label("Ещё", systemImage: "ellipsis")
                                .font(.subheadline.weight(.semibold))
                                .padding(.vertical, 10)
                                .padding(.horizontal, 14)
                                .background(Color(.secondarySystemBackground), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Все категории")
                    }
                    .padding(.horizontal)
                }
                .onChange(of: categoryID) { _, id in
                    guard let id else { return }
                    withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(id, anchor: .leading) }
                }
            }
            .padding(.horizontal, -16)
            if autoPicked && categoryID != nil {
                Text("Категория подобрана сама")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// Выбранная категория, затем частые; «Подписка» видна всегда.
    private var chipCategories: [ExpenseCategory] {
        var list = Array(orderedCategories.prefix(8))
        if let categoryID, let selected = orderedCategories.first(where: { $0.id == categoryID }) {
            list.removeAll { $0.id == categoryID }
            list.insert(selected, at: 0)
        }
        if !list.contains(where: \.isSubscription), let subscription = orderedCategories.first(where: \.isSubscription) {
            list.append(subscription)
        }
        return list
    }

    // MARK: 3. Подписка

    private var subscriptionPage: some View {
        VStack(spacing: 0) {
            stepBar(back: .details, showDay: false)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trimmedNote.isEmpty ? "Подписка" : savedNote)
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text("Уже платите или пока пробный период?")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    choice(trial: true, symbol: "hourglass", title: "Пробный период",
                           detail: "Пока бесплатно — напомню до списания")
                    choice(trial: false, symbol: "checkmark.circle", title: "Уже оплачено",
                           detail: "Записать трату сейчас")
                    if isTrial {
                        trialCard
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            mainButton(isTrial ? "Напомнить о списании" : "Записать трату") { save() }
                .padding(.top, 8)
        }
    }

    private func choice(trial: Bool, symbol: String, title: String, detail: String) -> some View {
        let selected = isTrial == trial
        return Button {
            withAnimation(.snappy) { isTrial = trial }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(selected ? palette.accent : Color.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? palette.accent : Color.secondary)
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? palette.accent : Color.clear, lineWidth: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var trialCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            DatePicker("Спишут", selection: $chargeDate, in: Calendar.current.startOfDay(for: .now)...,
                       displayedComponents: .date)
                .padding(.vertical, 10)
            Divider()
            HStack {
                Text("Напомнить")
                Spacer()
                Picker("Напомнить", selection: $remindDays) {
                    ForEach(Trial.reminderChoices, id: \.self) { days in
                        Text("за \(Fmt.count(days, "день", "дня", "дней"))").tag(days)
                    }
                }
                .labelsHidden()
            }
            .padding(.vertical, 6)
            Divider()
            Text(Trial.reminderNote(chargeDate: chargeDate, remindDaysBefore: remindDays))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
            Button { showCancelHelp = true } label: {
                Label("Как отменить подписку", systemImage: "questionmark.circle")
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }

    // MARK: Общее

    /// Наверху шагов 2 и 3: назад, сумма (нажать — поменять), закрыть.
    private func stepBar(back: Step, showDay: Bool) -> some View {
        let amount = input.value.map { currency.format($0) } ?? "0\u{00A0}\(currency.symbol)"
        return HStack(spacing: 8) {
            RoundButton(systemImage: "chevron.backward", label: "Назад") { go(back) }
            Spacer(minLength: 4)
            Button { go(.amount) } label: {
                Text(showDay ? "\(amount) · \(RuDate.dayTitle(date))" : amount)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 14)
                    .background(Color(.secondarySystemBackground), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Изменить сумму или день")
            Spacer(minLength: 4)
            RoundButton(systemImage: "xmark", label: "Закрыть") { dismiss() }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func mainButton(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!enabled)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    // MARK: Действия

    private func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        // Считаем один раз при открытии, чтобы ввод не подтормаживал.
        suggestions = store.suggestions
        templates = store.recentTemplates
        orderedCategories = store.categoriesByUsage
        if template?.payment == nil { payment = store.lastPayment }
        if template == nil {
            // Валюта прошлой траты — без перелива подсветки при открытии.
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { currency = store.vault.inputCurrency }
        }
    }

    private func go(_ next: Step) {
        if next != .details { noteFocused = false }
        step = next
    }

    private func press(_ key: AmountInput.Key) {
        if amountPrefilled {
            amountPrefilled = false
            // Подставленная сумма выделена: цифра набирает новую, «стереть» правит прежнюю.
            if key != .delete { input = AmountInput() }
        }
        scanStatus = nil
        input.press(key, fractionDigits: currency.fractionDigits)
    }

    /// Выбранный день, время — сейчас: трата «вчера» встаёт на нынешний час.
    private static func keepingTime(_ day: Date) -> Date {
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute], from: .now)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }

    /// Сумма в валюте итогов по курсам выбранного дня.
    private func converted(_ amount: Decimal, to target: Currency) -> Decimal {
        let rates = store.ratesForDay(date, currency: currency).rates
        let usd = currency == .base ? amount : amount / (rates[currency] ?? 1)
        return target == .base ? usd : usd * (rates[target] ?? 1)
    }

    private func useRecent(_ expense: Expense) {
        if input.isEmpty {
            currency = expense.currency
            input = AmountInput(amount: expense.amount, fractionDigits: expense.currency.fractionDigits)
            amountPrefilled = true
        }
        note = expense.note
        categoryTouched = true
        pickAutomatically(expense.categoryID)
        if !paymentTouched, let paid = expense.payment { payment = paid }
        go(.details)
    }

    private func apply(_ suggestion: Suggestion) {
        note = suggestion.note
        categoryTouched = true
        pickAutomatically(suggestion.categoryID)
        noteFocused = false
    }

    private func pick(_ category: ExpenseCategory) {
        categoryID = category.id
        categoryTouched = true
        autoPicked = false
        // Нажали «Подписку» сами — скорее всего, это пробный период (если трата не за прошлый день).
        if category.isSubscription {
            isTrial = template == nil && presetDate == nil && Calendar.current.isDateInToday(date)
        }
    }

    /// Категория подставилась сама (знакомое место, недавняя трата, чек) — значит, это уже оплаченное,
    /// даже если категория «Подписка». Пробный период выбирают сами.
    private func pickAutomatically(_ id: UUID) {
        categoryID = id
        autoPicked = true
        if store.category(for: id).isSubscription { isTrial = false }
    }

    private func readReceipt(_ image: UIImage) async {
        scanStatus = "Читаю чек…"
        let result = await ReceiptScanner.scan(image)
        withAnimation(.snappy) {
            if let amount = result.amount {
                input = AmountInput(amount: amount, fractionDigits: currency.fractionDigits)
                amountPrefilled = true
            }
            if let merchant = result.merchant, note.isEmpty {
                // Знакомый магазин — берём привычное название и категорию.
                if let known = SuggestionEngine.place(onReceipt: merchant, in: suggestions) {
                    note = known.note
                    if !categoryTouched { pickAutomatically(known.categoryID) }
                } else {
                    note = merchant.capitalized
                }
            }
        }
        scanStatus = result.amount == nil
            ? "Сумму не нашёл — наберите её"
            : "Проверьте сумму и нажмите «Далее»"
    }

    private func save() {
        guard let amount = input.value, let categoryID else { return }
        if subscriptionSelected && isTrial {
            store.upsert(Trial(note: savedNote, amount: amount, currency: currency, categoryID: categoryID,
                               chargeDate: Calendar.current.startOfDay(for: chargeDate), remindDaysBefore: remindDays))
            // Напоминание придёт, только если уведомления разрешены.
            Task { @MainActor in
                if await Reminders.requestPermission() { store.refreshReminders() }
            }
        } else {
            store.addExpense(amount: amount, currency: currency, categoryID: categoryID, note: savedNote, date: date,
                             payment: payment)
        }
        dismiss()
    }
}

// MARK: - Детали

/// Цифры, запятая и «стереть» — крупные клавиши на стекле.
private struct Keypad: View {
    let commaEnabled: Bool
    let onPress: (AmountInput.Key) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.self) { digit($0) }
                }
            }
            HStack(spacing: 10) {
                Button { onPress(.comma) } label: { Text(",") }
                    .disabled(!commaEnabled)
                    .accessibilityLabel("Запятая")
                digit(0)
                Button { onPress(.delete) } label: { Image(systemName: "delete.left") }
                    .accessibilityLabel("Стереть")
            }
        }
        .buttonStyle(KeyStyle())
    }

    private func digit(_ value: Int) -> some View {
        Button { onPress(.digit(value)) } label: { Text(String(value)) }
    }
}

private struct KeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title.weight(.medium))
            .fontDesign(.rounded)
            .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 64)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
            .contentShape(.rect)
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Круглая кнопка на стекле: закрыть, назад, сканировать чек.
private struct RoundButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 44

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: min(side, 60), height: min(side, 60))
                .background(.ultraThinMaterial, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Календарь для дня раньше вчерашнего: нажали на число — и готово.
private struct DaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    let onPick: (Date) -> Void

    init(day: Date, onPick: @escaping (Date) -> Void) {
        _day = State(initialValue: day)
        self.onPick = onPick
    }

    var body: some View {
        NavigationStack {
            DatePicker("День траты", selection: $day, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("Какой день?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { dismiss() }
                    }
                }
        }
        .onChange(of: day) { _, picked in
            onPick(picked)
            dismiss()
        }
    }
}

/// Фон ввода: мягкое свечение цветов валюты (флага её страны) поверх фона палитры.
/// Медленно дышит; при «Уменьшении движения» стоит на месте.
private struct CurrencyGlow: View {
    let currency: Currency
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                palette.background
                glow(geo.size)
                    .id(currency)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: currency)
        .accessibilityHidden(true)
    }

    private func glow(_ size: CGSize) -> some View {
        let side = max(size.width, size.height)
        let strength = colorScheme == .dark ? 0.55 : 0.4
        let colors = currency.glowColors
        return ZStack {
            blob(colors.0.opacity(strength), side: side * 0.95)
                .position(x: size.width * 0.12, y: size.height * 0.14)
            blob(colors.1.opacity(strength * 0.85), side: side * 0.8)
                .position(x: size.width * 0.96, y: size.height * 0.4)
        }
        .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, drift in
            content
                .scaleEffect(drift ? 1.08 : 1)
                .offset(x: drift ? 14 : -10, y: drift ? 18 : 0)
        } animation: { _ in
            .easeInOut(duration: 4.5)
        }
    }

    private func blob(_ color: Color, side: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: side / 2))
            .frame(width: side, height: side)
    }
}

private extension Currency {
    /// Два цвета подсветки — из флага страны; у доллара — зелень купюр и синева.
    var glowColors: (Color, Color) {
        switch self {
        case .usd: (rgb(0x2E9E5B), rgb(0x3C6FD1))
        case .lira: (rgb(0xE30A17), rgb(0xFF8A65))
        case .eur: (rgb(0x2551C9), rgb(0xFFCC00))
        case .rub: (rgb(0x1C57C9), rgb(0xD52B1E))
        case .uzs: (rgb(0x0099B5), rgb(0x1EB53A))
        case .aed: (rgb(0x00843D), rgb(0xEF3340))
        }
    }

    private func rgb(_ hex: UInt32) -> Color {
        Color(uiColor: UIColor(hex: hex))
    }
}

/// Категория капсулой: значок её цвета и название; выбранная залита своим цветом.
private struct CategoryChip: View {
    let category: ExpenseCategory
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: category.symbol)
                    .foregroundStyle(selected ? Color.white : category.color)
                Text(category.name)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(selected ? AnyShapeStyle(category.color) : AnyShapeStyle(Color(.secondarySystemBackground)), in: .capsule)
            .animation(.smooth(duration: 0.2), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Нажатие без прозрачности: плашка чуть проседает, как настоящая кнопка, и ничего не просвечивает.
private struct PressDown: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(duration: 0.25, bounce: 0.45), value: configuration.isPressed)
    }
}

/// «Картой ⇄ Наличными» — половинка рядом с днём. Нажали — цвет перетекает, значок и слово меняются,
/// по плашке пробегает блик. На наличные из купюры выпрыгивают монетки, на карту — от неё расходятся
/// круги, как от бесконтактной оплаты. Всё внутри плашки. С «Уменьшением движения» — только цвет и слово.
private struct PaymentSwitch: View {
    @Binding var selection: PaymentMethod
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var iconBox: CGFloat = 30
    @State private var cashTick = 0
    @State private var cardTick = 0

    var body: some View {
        let cash = selection == .cash
        Button { selection = cash ? .card : .cash } label: {
            HStack(spacing: 10) {
                Image(systemName: cash ? "banknote.fill" : "creditcard.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .frame(width: iconBox)
                Text(selection.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .id(selection)
                    .transition(.asymmetric(insertion: .offset(y: height * 0.55).combined(with: .opacity),
                                            removal: .offset(y: -height * 0.55).combined(with: .opacity)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(cash ? Self.cashInk : palette.background)
            .padding(.horizontal, Self.inset)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(cash ? Self.cashPaper : palette.accent)
            .overlay(alignment: .leading) {
                if !reduceMotion { effects.allowsHitTesting(false) }
            }
            .overlay { if !reduceMotion { shine.allowsHitTesting(false) } }
            .clipShape(.rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(PressDown())
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.3), value: selection)
        .onChange(of: selection) { _, now in
            if now == .cash { cashTick += 1 } else { cardTick += 1 }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: selection)
        .accessibilityLabel("Чем платили: \(selection.phrase)")
        .accessibilityHint("Нажмите, чтобы сменить")
    }

    /// Монетки и круги — из центра значка.
    private var effects: some View {
        let coin = height * 0.26
        return ZStack {
            ForEach(Self.coins.indices, id: \.self) { i in
                let toss = Self.coins[i]
                Circle()
                    .fill(Self.gold)
                    .overlay { Circle().strokeBorder(Self.goldEdge, lineWidth: 1.5).padding(coin * 0.16) }
                    .frame(width: coin, height: coin)
                    .phaseAnimator([0.0, 1.0], trigger: cashTick) { content, p in
                        content.modifier(CoinToss(progress: p, dx: toss.dx * height, rise: toss.rise * height,
                                                  fall: height * 0.8, spin: toss.spin))
                    } animation: { p in
                        p == 1 ? .linear(duration: 0.8).delay(Double(i) * 0.06) : nil
                    }
            }
            ForEach(0..<2, id: \.self) { i in
                Circle()
                    .strokeBorder(palette.background.opacity(0.7), lineWidth: 2)
                    .frame(width: iconBox, height: iconBox)
                    .phaseAnimator([0.0, 1.0], trigger: cardTick) { content, p in
                        content.modifier(Ripple(progress: p))
                    } animation: { p in
                        p == 1 ? .easeOut(duration: 0.7).delay(0.12 + Double(i) * 0.16) : nil
                    }
            }
        }
        .frame(width: iconBox, height: iconBox)
        .offset(x: Self.inset)
    }

    /// Блик, который один раз пробегает по плашке слева направо.
    private var shine: some View {
        GeometryReader { geo in
            LinearGradient(colors: [.clear, .white.opacity(0.32), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.height * 1.4)
                .rotationEffect(.degrees(18))
                .phaseAnimator([0.0, 1.0], trigger: selection) { content, p in
                    content.modifier(Sweep(progress: p, distance: geo.size.width + geo.size.height * 2))
                } animation: { p in
                    p == 1 ? .easeInOut(duration: 0.65).delay(0.08) : nil
                }
                .frame(maxHeight: .infinity)
        }
    }

    /// Куда летит каждая монетка: вбок и вверх (в высотах плашки), как крутится. Подпрыгивает в пределах
    /// плашки и падает за её нижний край.
    private static let coins: [(dx: CGFloat, rise: CGFloat, spin: Double)] = [
        (0.3, 0.32, 200), (0.75, 0.42, -260), (1.2, 0.34, 320), (1.7, 0.4, -180), (2.2, 0.3, 240),
    ]
    private static let inset: CGFloat = 14
    private static let cashPaper = Color(light: 0xE9E2C6, dark: 0x4A4632)
    private static let cashInk = Color(light: 0x3D4A2E, dark: 0xEDE6C8)
    private static let gold = Color(light: 0xE8B94A, dark: 0xF2C55C)
    private static let goldEdge = Color(light: 0xB8862A, dark: 0xB98D33)
}

/// Монетка: подпрыгивает и падает по дуге, крутясь. Видна только в полёте.
private struct CoinToss: ViewModifier, Animatable {
    var progress: Double
    let dx: CGFloat
    let rise: CGFloat
    let fall: CGFloat
    let spin: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = CGFloat(progress)
        // Парабола: в начале 0, потом вверх на rise, в конце вниз на fall.
        let y = (fall + 4 * rise) * p * p - 4 * rise * p
        return content
            .rotation3DEffect(.degrees(spin * progress), axis: (x: 0, y: 1, z: 0))
            .offset(x: dx * p, y: y)
            .opacity(progress > 0.001 && progress < 0.999 ? 1 : 0)
    }
}

/// Круг от бесконтактной оплаты: расходится и тает.
private struct Ripple: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.5 + 2.4 * progress)
            .opacity(progress > 0.001 && progress < 0.999 ? (1 - progress) * 0.9 : 0)
    }
}

/// Блик проходит из-за левого края за правый.
private struct Sweep: ViewModifier, Animatable {
    var progress: Double
    let distance: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .offset(x: -distance * 0.25 + distance * CGFloat(progress))
            .opacity(progress > 0.001 && progress < 0.999 ? 1 : 0)
    }
}

/// День — половинка рядом с оплатой, отрывной календарь. Нажали — «Сегодня» ⇄ «Вчера»: к сегодняшнему
/// вчерашний листок отрывается, ко вчерашнему — листок ложится сверху. Подержали — календарь для любого дня.
/// Если выбран другой день, листок показывает его, а нажатие возвращает «Сегодня».
private struct DaySwitch: View {
    let date: Date
    let onPick: (Date) -> Void
    let onCalendar: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 56
    /// Какой листок сейчас лежит сверху — отстаёт от date на время перелистывания.
    @State private var settled: Date?
    @State private var turn: PageTurn?
    @State private var pressing = false
    @State private var held = 0

    private struct PageTurn: Equatable {
        let top: Date
        let bottom: Date
        let forward: Bool
        let id = UUID()
    }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let shown = calendar.startOfDay(for: date)
        let isToday = calendar.isDateInToday(date)
        // В половинке тесно: другой день — просто день недели, число и месяц видны на листке.
        let title = isToday ? "Сегодня" : calendar.isDateInYesterday(date) ? "Вчера"
            : RuDate.weekdays[calendar.component(.weekday, from: date)].capitalized
        let toggle = { onPick(isToday ? yesterday : today) }
        HStack(spacing: 10) {
            pages(settled ?? shown)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .id(title)
                    .transition(.asymmetric(insertion: .offset(y: height * 0.5).combined(with: .opacity),
                                            removal: .offset(y: -height * 0.5).combined(with: .opacity)))
                // В две строки — так влезает и при крупном шрифте.
                Text("подержите — календарь")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped()
        }
        .padding(.horizontal, 8)
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        // Как у PressDown: проседает, а не становится прозрачной.
        .scaleEffect(pressing ? 0.97 : 1)
        .brightness(pressing ? -0.04 : 0)
        .animation(.spring(duration: 0.25, bounce: 0.45), value: pressing)
        .onTapGesture(perform: toggle)
        .onLongPressGesture(minimumDuration: 0.45) {
            held += 1
            onCalendar()
        } onPressingChanged: { pressing = $0 }
        .sensoryFeedback(.impact(weight: .medium), trigger: held)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.25), value: shown)
        .onAppear { settled = shown }
        .onChange(of: shown) { old, new in
            settled = new
            guard !reduceMotion else { return }
            turn = new > old ? PageTurn(top: old, bottom: new, forward: true) : PageTurn(top: new, bottom: old, forward: false)
        }
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("День: \(RuDate.dayTitle(date))")
        .accessibilityHint(isToday ? "Нажмите — вчера. Другой день — в действиях" : "Нажмите — сегодня. Другой день — в действиях")
        .accessibilityAction(.default, toggle)
        .accessibilityAction(named: "Выбрать день в календаре", onCalendar)
    }

    /// Листок сверху и тот, что под ним, пока один отрывается или ложится.
    private func pages(_ day: Date) -> some View {
        let size = CGSize(width: height * 0.72, height: height * 0.78)
        return ZStack {
            // Листки меняются сами, без общего затухания.
            if let turn {
                CalendarPage(day: turn.bottom, size: size)
                    .transition(.identity)
                TearingPage(day: turn.top, forward: turn.forward, size: size) {
                    if self.turn == turn { self.turn = nil }
                }
                .id(turn.id)
                .transition(.identity)
            } else {
                CalendarPage(day: day, size: size)
                    .transition(.identity)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Листок отрывного календаря: красная полоска с месяцем и число.
private struct CalendarPage: View {
    let day: Date
    let size: CGSize

    var body: some View {
        VStack(spacing: 0) {
            Text(RuDate.monthGenitive(day).prefix(3).uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 1)
                .background(Color.red)
            Text("\(Calendar.current.component(.day, from: day))")
                .font(.headline)
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .background(Color(.systemBackground))
        .clipShape(.rect(cornerRadius: 8))
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}

/// Листок, который отрывается вверх (вперёд по дням) или ложится сверху (назад).
private struct TearingPage: View {
    let day: Date
    let forward: Bool
    let size: CGSize
    let onDone: () -> Void
    @State private var progress: Double

    init(day: Date, forward: Bool, size: CGSize, onDone: @escaping () -> Void) {
        self.day = day
        self.forward = forward
        self.size = size
        self.onDone = onDone
        _progress = State(initialValue: forward ? 0 : 1)
    }

    var body: some View {
        CalendarPage(day: day, size: size)
            .modifier(PageTear(progress: progress))
            .onAppear {
                withAnimation(forward ? .easeIn(duration: 0.45) : .spring(duration: 0.5, bounce: 0.35)) {
                    progress = forward ? 1 : 0
                } completion: {
                    onDone()
                }
            }
    }
}

/// 0 — листок лежит; 1 — оторван: поднялся за верхний край, повернулся и растаял.
private struct PageTear: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(-105 * progress), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.45)
            .rotationEffect(.degrees(-9 * progress), anchor: .topLeading)
            .offset(y: -4 * progress)
            .opacity(progress < 0.75 ? 1 : max(0, (1 - progress) / 0.25))
    }
}

// MARK: - Новый доход

/// Новый доход на весь экран — как новая трата, из тех же деталей:
/// 1. Сколько — крупная сумма с бегущими цифрами на своей клавиатуре, подсветка цветов валюты, отрывной
///    календарь дня и недавние доходы: одно касание — сумма, валюта и источник уже на месте.
/// 2. Откуда — плитки источников («Пенсия», «Аренда (Турция)», «Свой»…) и комментарий.
struct AddIncomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int { case amount, source }

    @State private var step: Step = .amount
    @State private var input = AmountInput()
    @State private var amountPrefilled = false
    @State private var currency: Currency = .usd
    @State private var date = Date.now
    @State private var sourceID: UUID?
    @State private var note = ""
    @State private var pickingDay = false
    @State private var newSource: ExpenseCategory?
    @State private var isSetUp = false
    @State private var saved = 0
    @FocusState private var noteFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 64

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                amountPage
                    .frame(width: geo.size.width, height: geo.size.height)
                    .accessibilityHidden(step != .amount)
                    .allowsHitTesting(step == .amount)
                sourcePage
                    .frame(width: geo.size.width, height: geo.size.height)
                    .accessibilityHidden(step != .source)
                    .allowsHitTesting(step == .source)
            }
            .offset(x: -CGFloat(step.rawValue) * geo.size.width)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: step)
        }
        // Тот же закреплённый размер текста, что во всём приложении, — и на весь экран ввода.
        .appTextSize()
        .background { CurrencyGlow(currency: currency) }
        .onAppear(perform: setUp)
        .onChange(of: step) { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        .sheet(isPresented: $pickingDay) {
            DaySheet(day: date) { date = Self.keepingTime($0) }
        }
        .sheet(item: $newSource) { source in
            CategoryEditView(category: source, income: true) { sourceID = $0.id }
        }
        .sensoryFeedback(.selection, trigger: sourceID)
        .sensoryFeedback(.selection, trigger: currency)
        .sensoryFeedback(.success, trigger: saved)
    }

    // MARK: 1. Сколько

    private var amountPage: some View {
        VStack(spacing: 0) {
            HStack {
                RoundButton(systemImage: "xmark", label: "Закрыть") { dismiss() }
                Spacer(minLength: 8)
                currencyMenu
                Spacer(minLength: 8)
                // Пустое место справа — чтобы валюта стояла ровно посередине, как на экране траты.
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer(minLength: 12)
            amountDisplay
            caption
                .padding(.top, 4)
            Spacer(minLength: 12)

            VStack(spacing: 8) {
                if !recent.isEmpty { recentStrip }
                DaySwitch(date: date, onPick: { date = Self.keepingTime($0) }, onCalendar: { pickingDay = true })
                    .padding(.horizontal)
            }
            .padding(.bottom, 12)
            Keypad(commaEnabled: currency.fractionDigits > 0) { press($0) }
                .padding(.horizontal)
            mainButton("Далее", enabled: input.value != nil) { step = .source }
                .padding(.top, 12)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.selection, trigger: input)
    }

    /// «25 000 ₺» — крупно, цифры перелистываются при наборе; знак валюты помельче.
    private var amountDisplay: some View {
        let size = min(amountSize, 68)
        return (Text(input.isEmpty ? input.display : "+" + input.display)
            .foregroundStyle(input.isEmpty ? Color.secondary : palette.accent)
         + Text("\u{00A0}" + currency.symbol)
            .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.secondary))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.2), value: input)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(amountPrefilled ? palette.accent.opacity(0.2) : Color.clear, in: .rect(cornerRadius: 16))
            .padding(.horizontal)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Сумма дохода")
            .accessibilityValue(input.value.map { currency.format($0) } ?? "не введена")
    }

    private var caption: some View {
        let display = store.displayCurrency
        return Group {
            if let value = input.value, display != currency {
                Text("≈ " + display.format(store.vault.rates.convert(value, from: currency, to: display).rounded(scale: 2)))
                    .monospacedDigit()
            } else if input.isEmpty {
                Text("Сколько получили?")
            } else {
                Text(" ").accessibilityHidden(true)
            }
        }
        .font(.title3)
        .foregroundStyle(.secondary)
    }

    private var currencyMenu: some View {
        Menu {
            ForEach(Currency.allCases) { cur in
                Button {
                    currency = cur
                    input.fit(fractionDigits: cur.fractionDigits)
                } label: {
                    if cur == currency {
                        Label("\(cur.flag) \(cur.code) — \(cur.name)", systemImage: "checkmark")
                    } else {
                        Text("\(cur.flag) \(cur.code) — \(cur.name)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(currency.flag) \(currency.code)")
                    .fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(Color.primary)
        .accessibilityLabel("Валюта: \(currency.name)")
    }

    /// Недавние разные доходы (по источнику и валюте): пенсия, аренда — суммы обычно повторяются.
    private var recent: [Income] {
        var seen = Set<String>()
        return store.vault.incomes.sorted { $0.date > $1.date }.filter { income in
            seen.insert("\(income.sourceID)|\(income.currency.code)").inserted
        }
        .prefix(4)
        .map { $0 }
    }

    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Недавние")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recent) { income in
                        let source = store.incomeSource(for: income.sourceID)
                        Button { useRecent(income) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: source.symbol)
                                    .foregroundStyle(source.color)
                                Text(source.name)
                                Text(income.currency.format(income.amount))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            .lineLimit(1)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                            .background(Color(.secondarySystemBackground), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Заполнить, как в прошлый раз")
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    // MARK: 2. Откуда

    private var sourcePage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                RoundButton(systemImage: "chevron.backward", label: "Назад") { noteFocused = false; step = .amount }
                Spacer(minLength: 4)
                Button { noteFocused = false; step = .amount } label: {
                    Text("+\(input.value.map { currency.format($0) } ?? "0") · \(RuDate.dayTitle(date))")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(palette.accent)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .background(Color(.secondarySystemBackground), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Изменить сумму или день")
                Spacer(minLength: 4)
                RoundButton(systemImage: "xmark", label: "Закрыть") { dismiss() }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Откуда?")
                        .font(.largeTitle.weight(.bold))
                    CategoryGrid(categories: store.vault.incomeSources, selection: sourceID) { source in
                        sourceID = source.id
                    } onAdd: {
                        newSource = ExpenseCategory(name: "", symbol: "house.fill", colorName: "teal")
                    }
                    TextField("Комментарий, например «за октябрь»", text: $note)
                        .focused($noteFocused)
                        .submitLabel(.done)
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)

            mainButton(sourceID == nil ? "Выберите, откуда" : "Сохранить", enabled: sourceID != nil && input.value != nil, action: save)
        }
    }

    private func mainButton(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!enabled)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    // MARK: Действия

    private func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        // Как в прошлый раз: доходы обычно приходят в одной валюте и из тех же мест.
        let last = store.vault.incomes.max { $0.date < $1.date }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { currency = last?.currency ?? store.displayCurrency }
        sourceID = last?.sourceID
    }

    private func press(_ key: AmountInput.Key) {
        if amountPrefilled {
            amountPrefilled = false
            if key != .delete { input = AmountInput() }
        }
        input.press(key, fractionDigits: currency.fractionDigits)
    }

    private func useRecent(_ income: Income) {
        currency = income.currency
        input = AmountInput(amount: income.amount, fractionDigits: income.currency.fractionDigits)
        amountPrefilled = true
        sourceID = income.sourceID
        step = .source
    }

    private func save() {
        guard let amount = input.value, let sourceID else { return }
        store.addIncome(amount: amount, currency: currency, sourceID: sourceID, note: note, date: date)
        saved += 1
        dismiss()
    }

    private static func keepingTime(_ day: Date) -> Date {
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute], from: .now)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }
}
