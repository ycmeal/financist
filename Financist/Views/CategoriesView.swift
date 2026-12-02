import SwiftUI

/// Категории трат и источники дохода — в одном месте, переключателем сверху.
/// Нажатие открывает правку: название, цвет, значок; там же — удалить.
struct CategoriesView: View {
    enum Kind: Hashable {
        case spending, income
    }

    @Environment(AppStore.self) private var store
    @State private var kind: Kind
    @State private var editing: ExpenseCategory?
    @State private var editingSource: ExpenseCategory?

    init(kind: Kind = .spending) {
        _kind = State(initialValue: kind)
    }

    var body: some View {
        List {
            Section {
                Picker("Чьи категории", selection: $kind) {
                    Text("Траты · \(store.vault.categories.count)").tag(Kind.spending)
                    Text("Доходы · \(store.vault.incomeSources.count)").tag(Kind.income)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("Нажмите, чтобы поменять название, цвет или значок.")
            }

            switch kind {
            case .spending: spending
            case .income: income
            }
        }
        .warmListBackground()
        .navigationTitle("Категории")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(item: $editing) { CategoryEditView(category: $0) }
        .sheet(item: $editingSource) { CategoryEditView(category: $0, income: true) }
    }

    @ViewBuilder
    private var spending: some View {
        Section {
            ForEach(store.vault.categories) { category in
                Button { editing = category } label: {
                    CategoryListRow(category: category, count: store.expenseCount(in: category.id),
                                    countLabel: Fmt.count(store.expenseCount(in: category.id), "трата", "траты", "трат"),
                                    subtitle: category.isSubscription ? "Пробные подписки с напоминанием" : nil)
                }
                .tint(Color.primary)
                .deleteDisabled(category.isSubscription)
            }
            .onMove { store.moveCategories(from: $0, to: $1) }
            .onDelete { offsets in
                store.deleteCategories(ids: offsets.map { store.vault.categories[$0].id })
            }
        } header: {
            HStack {
                Text("Категория")
                Spacer()
                Text("Трат всего")
            }
        } footer: {
            Text("Порядок здесь — порядок в «Ещё» при вводе траты: «Изменить» вверху, потом перетащите. Если удалить категорию, её траты перейдут в «\(ExpenseCategory.otherName)». «Подписку» удалить нельзя: с ней приходят напоминания о пробных подписках.")
        }

        Section {
            Button {
                editing = ExpenseCategory(name: "", symbol: "star.fill", colorName: "orange")
            } label: {
                Label("Новая категория", systemImage: "plus.circle.fill")
                    .fontWeight(.semibold)
            }
        }
    }

    @ViewBuilder
    private var income: some View {
        Section {
            ForEach(store.vault.incomeSources) { source in
                Button { editingSource = source } label: {
                    CategoryListRow(category: source, count: store.incomeCount(in: source.id),
                                    countLabel: Fmt.count(store.incomeCount(in: source.id), "доход", "дохода", "доходов"),
                                    subtitle: nil)
                }
                .tint(Color.primary)
            }
            .onDelete { offsets in
                store.deleteIncomeSources(ids: offsets.map { store.vault.incomeSources[$0].id })
            }
        } header: {
            HStack {
                Text("Источник")
                Spacer()
                Text("Доходов всего")
            }
        } footer: {
            Text("Например: «Аренда (Турция)», «Аренда (ОАЭ)», «АС». Если удалить источник, его доходы перейдут в «\(ExpenseCategory.otherName)».")
        }

        Section {
            Button {
                editingSource = ExpenseCategory(name: "", symbol: "house.fill", colorName: "teal")
            } label: {
                Label("Новый источник", systemImage: "plus.circle.fill")
                    .fontWeight(.semibold)
            }
        }
    }
}

/// Строка списка категорий: значок, название (и пояснение), сколько всего трат или доходов.
private struct CategoryListRow: View {
    let category: ExpenseCategory
    let count: Int
    let countLabel: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(category: category)
                .overlay(alignment: .topTrailing) {
                    if category.isSubscription { SubscriptionBadge() }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(countLabel)
            }
        }
    }
}

/// Правка категории (или источника дохода) по шагам: как будет выглядеть, название, цвет, значок по темам,
/// внизу — удалить.
struct CategoryEditView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var category: ExpenseCategory
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool
    /// true — это источник дохода (Настройки → «Категории» → «Доходы» или «Свой» при вводе дохода).
    private let isIncome: Bool
    private let onSave: (ExpenseCategory) -> Void

    init(category: ExpenseCategory, income: Bool = false, onSave: @escaping (ExpenseCategory) -> Void = { _ in }) {
        _category = State(initialValue: category)
        isIncome = income
        self.onSave = onSave
    }

    private var isNew: Bool {
        !(isIncome ? store.vault.incomeSources : store.vault.categories).contains { $0.id == category.id }
    }
    private var trimmedName: String { category.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var count: Int { isIncome ? store.incomeCount(in: category.id) : store.expenseCount(in: category.id) }
    /// «Подписку» не удалить: на ней держатся пробные подписки. И последнюю категорию тоже.
    private var canDelete: Bool {
        guard !isNew, !category.isSubscription else { return false }
        return (isIncome ? store.vault.incomeSources.count : store.vault.categories.count) > 1
    }

    private let colorColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
    private let symbolColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: category.symbol)
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 76, height: 76)
                            .background(category.color, in: .rect(cornerRadius: 21))
                            .accessibilityHidden(true)
                        Text(trimmedName.isEmpty ? "Без названия" : trimmedName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(trimmedName.isEmpty ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        if !isNew && count > 0 {
                            Text(isIncome ? Fmt.count(count, "доход", "дохода", "доходов") : Fmt.count(count, "трата", "траты", "трат"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Название", text: $category.name)
                        .focused($nameFocused)
                } header: {
                    Text("Название")
                } footer: {
                    Text(isIncome ? "Например: «Аренда (Турция)», «Аренда (ОАЭ)», «АС»." : "Например: «Рынок», «Бензин», «Внуки».")
                }

                Section("Цвет") {
                    LazyVGrid(columns: colorColumns, spacing: 12) {
                        ForEach(CategoryPalette.names, id: \.self) { name in
                            let selected = category.colorName == name
                            Button { category.colorName = name } label: {
                                Circle()
                                    .fill(CategoryPalette.color(named: name))
                                    .frame(width: 34, height: 34)
                                    .padding(3)
                                    .overlay {
                                        if selected {
                                            Circle().stroke(CategoryPalette.color(named: name), lineWidth: 2.5)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(CategoryPalette.title(named: name))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("Значок") {
                    ForEach(CategoryPalette.symbolGroups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: symbolColumns, spacing: 6) {
                                ForEach(group.symbols, id: \.self) { symbol in
                                    symbolButton(symbol)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if canDelete {
                    Section {
                        Button(isIncome ? "Удалить источник" : "Удалить категорию", role: .destructive) {
                            confirmDelete = true
                        }
                    } footer: {
                        if count > 0 {
                            Text(isIncome
                                 ? "\(Fmt.count(count, "доход перейдёт", "дохода перейдут", "доходов перейдут")) в «\(ExpenseCategory.otherName)»."
                                 : "\(Fmt.count(count, "трата перейдёт", "траты перейдут", "трат перейдут")) в «\(ExpenseCategory.otherName)».")
                        }
                    }
                }
            }
            .warmListBackground()
            .navigationTitle(isIncome ? (isNew ? "Новый источник" : "Источник дохода") : (isNew ? "Новая категория" : "Категория"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        category.name = trimmedName
                        if isIncome { store.upsertIncomeSource(category) } else { store.upsert(category) }
                        onSave(category)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .confirmationDialog(isIncome ? "Удалить источник «\(trimmedName)»?" : "Удалить категорию «\(trimmedName)»?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if isIncome { store.deleteIncomeSources(ids: [category.id]) } else { store.deleteCategories(ids: [category.id]) }
                    dismiss()
                }
            }
            .onAppear { if isNew { nameFocused = true } }
        }
    }

    private func symbolButton(_ symbol: String) -> some View {
        let selected = category.symbol == symbol
        return Button { category.symbol = symbol } label: {
            Image(systemName: symbol)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? category.color : Color.secondary)
                .background(selected ? category.color.opacity(0.18) : Color.secondary.opacity(0.08),
                            in: .rect(cornerRadius: 11))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 11).stroke(category.color, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
