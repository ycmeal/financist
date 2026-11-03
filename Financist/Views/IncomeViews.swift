import SwiftUI

extension Color {
    /// Суммы трат — мягкий, «бело-красный»: видно, что это расход, но не кричит. Доходы — акцентным цветом.
    static let spendInk = Color(light: 0xB5473F, dark: 0xF5B8B2)
}

/// Новый доход или правка записанного: сколько, в какой валюте, откуда, когда.
struct IncomeFormView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    private let original: Income?
    @State private var amountText = ""
    @State private var currency: Currency = .usd
    @State private var sourceID: UUID?
    @State private var date = Date.now
    @State private var note = ""
    @State private var newSource: ExpenseCategory?
    @State private var confirmDelete = false
    @State private var isSetUp = false
    @FocusState private var amountFocused: Bool

    init(income: Income? = nil) {
        original = income
    }

    private var amount: Decimal? {
        guard let value = Decimal.parse(amountText), value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title.weight(.semibold))
                            .monospacedDigit()
                            .focused($amountFocused)
                            .accessibilityLabel("Сумма дохода")
                        Picker("Валюта", selection: $currency) {
                            ForEach(Currency.allCases) { Text("\($0.flag) \($0.code)").tag($0) }
                        }
                        .labelsHidden()
                    }
                } header: {
                    Text("Сколько получили")
                } footer: {
                    if let amount, currency != store.displayCurrency {
                        let other = store.displayCurrency
                        Text("≈ \(other.format(store.vault.rates.convert(amount, from: currency, to: other).rounded(scale: other.fractionDigits)))")
                    }
                }

                Section("Откуда") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                        ForEach(store.vault.incomeSources) { source in
                            SourceChip(source: source, selected: source.id == sourceID) { sourceID = source.id }
                        }
                        Button {
                            newSource = ExpenseCategory(name: "", symbol: "house.fill", colorName: "teal")
                        } label: {
                            Label("Свой", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Новый источник дохода")
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    DatePicker("Когда", selection: $date, in: ...Date.now, displayedComponents: .date)
                    TextField("Комментарий, например «за октябрь»", text: $note)
                }

                if original != nil {
                    Section {
                        Button("Удалить доход", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .warmListBackground()
            .navigationTitle(original == nil ? "Новый доход" : "Доход")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save)
                        .disabled(amount == nil || sourceID == nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Скрыть") { amountFocused = false }
                }
            }
            .confirmationDialog("Удалить этот доход?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let original { store.deleteIncome(id: original.id) }
                    dismiss()
                }
            }
            .sheet(item: $newSource) { source in
                CategoryEditView(category: source, income: true) { sourceID = $0.id }
            }
            .onAppear(perform: setUp)
        }
    }

    private func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        if let original {
            amountText = original.amount.inputString
            currency = original.currency
            sourceID = original.sourceID
            date = original.date
            note = original.note
        } else {
            // Как в прошлый раз: доходы обычно приходят в одной валюте и из тех же мест.
            let last = store.vault.incomes.max { $0.date < $1.date }
            currency = last?.currency ?? store.displayCurrency
            sourceID = last?.sourceID ?? store.vault.incomeSources.first?.id
            amountFocused = true
        }
    }

    private func save() {
        guard let amount, let sourceID else { return }
        if var income = original {
            // День или валюта поменялись — курс того дня; иначе остаётся прежний снимок.
            if !Calendar.current.isDate(income.date, inSameDayAs: date) || income.currency != currency {
                let day = store.ratesForDay(date, currency: currency)
                income.rates = day.rates
                income.ratesPending = !day.exact
            }
            income.amount = amount
            income.currency = currency
            income.sourceID = sourceID
            income.date = date
            income.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            store.upsert(income)
        } else {
            // Сегодня — с текущим временем, другой день — с тем же временем суток.
            store.addIncome(amount: amount, currency: currency, sourceID: sourceID, note: note, date: date)
        }
        dismiss()
    }
}

/// Источник дохода в сетке выбора: значок и название.
private struct SourceChip: View {
    let source: ExpenseCategory
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: source.symbol)
                    .foregroundStyle(source.color)
                Text(source.name)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? source.color.opacity(0.22) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(source.color, lineWidth: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Доход в списке: значок источника, время под ним, «+25 000 ₺» акцентным цветом.
struct IncomeRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    let income: Income
    var showDate = false
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 34

    var body: some View {
        let source = store.incomeSource(for: income.sourceID)
        let second = [Currency.usd, store.displayCurrency].first { $0 != income.currency }
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 5) {
                CategoryIcon(category: source)
                Text(RuDate.time(income.date))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: iconSize)
            }
            AdaptiveRow(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name)
                    let sub = subtitle
                    if !sub.isEmpty {
                        Text(sub)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("+" + income.currency.format(income.amount))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                    if let second {
                        Text("≈ " + second.format(income.amount(in: second).rounded(scale: second.fractionDigits)))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Доход: \(source.name), \(income.currency.format(income.amount))")
    }

    /// «Доход · за октябрь»; в списках с датами — ещё и день.
    private var subtitle: String {
        var parts = ["Доход"]
        if showDate { parts.append(RuDate.dayTitle(income.date)) }
        if !income.note.isEmpty { parts.append(income.note) }
        return parts.joined(separator: " · ")
    }
}

/// Список доходов (источник из «Итогов»): нажатие — правка.
struct IncomeListView: View {
    @Environment(AppStore.self) private var store
    let title: String
    let ids: Set<UUID>
    @State private var editing: Income?

    var body: some View {
        let incomes = store.vault.incomes.filter { ids.contains($0.id) }.sorted { $0.date > $1.date }
        List(incomes) { income in
            Button { editing = income } label: { IncomeRow(income: income, showDate: true) }
                .tint(Color.primary)
        }
        .warmListBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { IncomeFormView(income: $0) }
    }
}

/// Настройки → «Источники дохода»: свои категории доходов — добавить, переименовать, удалить.
struct IncomeSourcesView: View {
    @Environment(AppStore.self) private var store
    @State private var editing: ExpenseCategory?

    var body: some View {
        List {
            Section {
                ForEach(store.vault.incomeSources) { source in
                    Button { editing = source } label: {
                        HStack(spacing: 12) {
                            CategoryIcon(category: source)
                            Text(source.name)
                            Spacer(minLength: 0)
                            let count = store.incomeCount(in: source.id)
                            if count > 0 {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(Fmt.count(count, "доход", "дохода", "доходов"))
                            }
                        }
                    }
                    .tint(Color.primary)
                }
                .onDelete { offsets in
                    store.deleteIncomeSources(ids: offsets.map { store.vault.incomeSources[$0].id })
                }
            } footer: {
                Text("Например: «Аренда (Турция)», «Аренда (ОАЭ)», «АС». Если удалить источник, его доходы перейдут в «\(ExpenseCategory.otherName)».")
            }
        }
        .warmListBackground()
        .navigationTitle("Источники дохода")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = ExpenseCategory(name: "", symbol: "house.fill", colorName: "teal")
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Новый источник дохода")
            }
        }
        .sheet(item: $editing) { CategoryEditView(category: $0, income: true) }
    }
}
