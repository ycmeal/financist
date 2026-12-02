import SwiftUI

/// Вкладка «Доходы» — как «Траты»: та же картинка с приветствием, курсом и примерным балансом,
/// итоги месяца и года, откуда пришли деньги, большая кнопка «Добавить доход» и история по дням.
struct IncomesView: View {
    @Environment(AppStore.self) private var store
    @State private var adding = false
    @State private var editing: Income?
    @State private var deleting: Income?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in list(geo) }
                .animation(.snappy, value: store.vault.incomes)
                .navigationTitle("Доходы")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                // Новый доход — на весь экран, как новая трата; правка — обычной формой.
                .fullScreenCover(isPresented: $adding) { AddIncomeView() }
                .sheet(item: $editing) { IncomeFormView(income: $0) }
                .confirmationDialog("Удалить этот доход?", isPresented: deleteAsked, titleVisibility: .visible,
                                    presenting: deleting) { income in
                    Button("Удалить", role: .destructive) { store.deleteIncome(id: income.id) }
                }
                .sensoryFeedback(trigger: store.vault.incomes.count) { old, new in
                    new > old ? .success : .impact(weight: .light)
                }
        }
    }

    private var deleteAsked: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) { Text("") }
        ToolbarItem(placement: .topBarLeading) { SettingsButton() }
        ToolbarItemGroup(placement: .topBarTrailing) {
            DisplayCurrencyMenu()
            NavigationLink { IncomeSourcesView() } label: { Image(systemName: "square.grid.2x2") }
                .accessibilityLabel("Источники дохода")
        }
    }

    private func list(_ geo: GeometryProxy) -> some View {
        let place = store.headerPlace
        return List {
            Section {
                CityGreeting(place: place)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .frame(minHeight: greetingHeight(geo), alignment: .top)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 0, trailing: 20))

            Section { IncomeSummaryHeader { adding = true } }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            if store.vault.incomes.isEmpty {
                ContentUnavailableView {
                    Label("Доходов пока нет", systemImage: "arrow.down.circle")
                } description: {
                    Text("Пенсия, аренда, подработка — нажмите «Добавить доход». Тогда на картинке появится примерный баланс.")
                }
                .listRowBackground(Color.clear)
            } else {
                monthSources
                history
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .background(alignment: .top) {
            CityBackdrop(place: place, visit: store.headerVisit,
                         height: CityBackdrop.height(forWidth: geo.size.width))
                .ignoresSafeArea(edges: .top)
        }
        .warmListBackground()
    }

    private var history: some View {
        ForEach(groupedDays(store.vault.incomes), id: \.day) { group in
            Section {
                ForEach(group.items) { incomeButton($0) }
            } header: {
                IncomeDayHeader(day: group.day, items: group.items)
            }
        }
    }

    private func groupedDays(_ incomes: [Income]) -> [(day: Date, items: [Income])] {
        let groups = Dictionary(grouping: incomes) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in (day, groups[day]!.sorted { $0.date > $1.date }) }
    }

    /// Как на «Тратах»: итоги начинаются там, где картинка уходит в фон.
    private func greetingHeight(_ geo: GeometryProxy) -> CGFloat {
        max(96, CityBackdrop.height(forWidth: geo.size.width) - geo.safeAreaInsets.top - 34)
    }

    private func incomeButton(_ income: Income) -> some View {
        Button { editing = income } label: { IncomeRow(income: income) }
            .tint(Color.primary)
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { deleting = income } label: { Label("Удалить", systemImage: "trash") }
            }
            .contextMenu {
                Button { editing = income } label: { Label("Изменить", systemImage: "pencil") }
                Button(role: .destructive) { deleting = income } label: { Label("Удалить", systemImage: "trash") }
            }
    }

    /// Своя маленькая статистика: откуда пришли деньги в этом месяце и как это по сравнению с прошлым.
    @ViewBuilder
    private var monthSources: some View {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: .now) ?? DateInterval(start: .now, duration: 1)
        let previous = calendar.date(byAdding: .month, value: -1, to: month.start)
            .flatMap { calendar.dateInterval(of: .month, for: $0) }
        let report = IncomeReport(all: store.vault.incomes, interval: month, previous: previous,
                                  currency: store.displayCurrency, source: { store.incomeSource(for: $0) })
        if !report.bySource.isEmpty {
            Section {
                ForEach(report.bySource) { item in
                    SourceShareRow(item: item, currency: store.displayCurrency)
                }
                Button {
                    store.statsJump = .now
                    store.selectedTab = .stats
                } label: {
                    Label("Все итоги — доходы и траты вместе", systemImage: "chart.pie")
                }
            } header: {
                Text("Откуда в \(RuDate.monthPrepositional(.now))")
            } footer: {
                if let trend = report.trendText(periodWord: "прошлом месяце") { Text(trend) }
            }
        }
    }
}

/// «Ноябрь +2 272 $», «2026 +9 800 $» и большая кнопка «Добавить доход».
private struct IncomeSummaryHeader: View {
    @Environment(AppStore.self) private var store
    let onAdd: () -> Void

    var body: some View {
        let currency = store.displayCurrency
        let calendar = Calendar.current
        let year = store.vault.incomes.filter { calendar.isDate($0.date, equalTo: .now, toGranularity: .year) }.total(in: currency)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TotalTile(title: RuDate.monthNominative(.now).capitalized,
                          value: "+" + currency.format(store.earnedThisMonth(in: currency).rounded(scale: 0)))
                TotalTile(title: "За \(calendar.component(.year, from: .now)) год",
                          value: "+" + currency.format(year.rounded(scale: 0)))
            }
            Button(action: onAdd) {
                Text("\(Image(systemName: "plus")) Добавить доход")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityLabel("Добавить доход")
        }
        .padding(.horizontal, 4)
    }
}

/// Источник с долей за месяц: значок, название, сумма и полоска.
private struct SourceShareRow: View {
    let item: IncomeReport.SourceTotal
    let currency: Currency

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(category: item.source)
            VStack(alignment: .leading, spacing: 6) {
                AdaptiveRow(spacing: 8) {
                    Text(item.source.name)
                    Spacer(minLength: 0)
                    Text(currency.format(item.total.rounded(scale: 0)))
                        .monospacedDigit()
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(item.source.color)
                            .frame(width: max(6, geo.size.width * item.share))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((item.share * 100).rounded()))%")
    }
}

/// Заголовок дня: день и сколько пришло.
private struct IncomeDayHeader: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    let day: Date
    let items: [Income]

    var body: some View {
        let currency = store.displayCurrency
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(RuDate.dayTitle(day))
                Spacer()
                Text("+" + currency.format(items.total(in: currency).rounded(scale: 2)))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
            }
            Text(RuDate.dayTitle(day))
        }
        .font(.subheadline.weight(.semibold))
        .textCase(nil)
    }
}
