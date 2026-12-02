import Charts
import SwiftUI

struct StatsView: View {
    var body: some View {
        NavigationStack {
            StatsContent(period: .month, anchor: .now)
                .navigationTitle("Итоги")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                    ToolbarItem(placement: .topBarTrailing) { DisplayCurrencyMenu() }
                }
        }
        .undoToast()
    }
}

/// Разделы «Итогов» — кнопками под периодом.
enum StatsSection: String, CaseIterable, Identifiable {
    case overview, trend, calendar, compare

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Обзор"
        case .trend: "Динамика"
        case .calendar: "Календарь"
        case .compare: "Сравнение"
        }
    }
}

/// Итоги месяца или года. Всё считается на устройстве.
struct StatsContent: View {
    @Environment(\.palette) private var palette
    @Environment(AppStore.self) private var store
    @State private var period: StatsPeriod
    @State private var anchor: Date
    @State private var keepAnchor = false
    @State private var section: StatsSection = .overview
    /// День, нажатый в календаре месяца: его траты — сразу под календарём.
    @State private var selectedDay: Date?
    @State private var editing: Expense?
    @State private var addingOn: PresetDay?
    @State private var editingIncome: Income?
    private let showsPicker: Bool

    init(period: StatsPeriod, anchor: Date, showsPicker: Bool = true) {
        _period = State(initialValue: period)
        _anchor = State(initialValue: anchor)
        self.showsPicker = showsPicker
    }

    var body: some View {
        let report = StatsReport(all: store.vault.expenses, period: period, anchor: anchor,
                                 currency: store.displayCurrency, category: { store.category(for: $0) })
        let income = incomeReport(report)
        let previous = StatsDetails.previousSpan(of: report.interval, component: period.component)
        List {
            Section {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        if showsPicker {
                            Picker("Период", selection: $period) {
                                ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }
                        Spacer(minLength: 0)
                        PeriodNavigator(title: title(report.interval), canGoForward: report.interval.end <= .now) {
                            shift($0)
                        }
                    }
                    .padding(.horizontal, 16)
                    SectionPills(selection: $section)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            switch section {
            case .overview: overview(report)
            case .trend: trend(report)
            case .calendar: calendar(report)
            case .compare: compare(report, income, previous)
            }

            if showsPicker && (section == .overview || section == .compare) {
                Section {
                    NavigationLink {
                        MonthsHistoryView()
                    } label: {
                        Label("Все месяцы", systemImage: "calendar")
                    }
                }
            }
        }
        .warmListBackground()
        .animation(.snappy, value: anchor)
        .animation(.snappy, value: section)
        .onChange(of: period) {
            selectedDay = nil
            if keepAnchor { keepAnchor = false } else { anchor = .now }
        }
        .onChange(of: anchor) { selectedDay = nil }
        .sheet(item: $editing) { ExpenseDetailView(expense: $0) }
        .sheet(item: $editingIncome) { IncomeFormView(income: $0) }
        .fullScreenCover(item: $addingOn) { AddExpenseView(presetDate: $0.date) }
        .onAppear(perform: applyJump)
        .onChange(of: store.statsJump) { applyJump() }
    }

    private var emptySection: some View {
        ContentUnavailableView("Трат нет", systemImage: "leaf",
                               description: Text("За этот период ничего не записано."))
            .listRowBackground(Color.clear)
    }

    // MARK: Обзор

    @ViewBuilder
    private func overview(_ report: StatsReport) -> some View {
        if report.total == 0 {
            emptySection
        } else {
            let days = StatsDetails.elapsedDays(report.interval)
            Section {
                DonutChart(report: report, days: days)
                if let trend = report.trend {
                    InsightRow(insight: trend)
                }
                MiniStatsRow(items: overviewStats(report, days: days))
            }

            Section {
                let top = report.byCategory.first?.total ?? 0
                ForEach(report.byCategory) { item in
                    NavigationLink {
                        CategoryDetailView(categoryID: item.category.id, period: period, interval: report.interval)
                    } label: {
                        CategoryShareRow(item: item, currency: report.currency, top: top)
                    }
                }
            } header: {
                Text("Категории")
            } footer: {
                Text("Число рядом с категорией — сколько раз тратили. Нажмите — покажу подробно.")
            }

            if !report.insights.isEmpty {
                Section("Главное") {
                    ForEach(report.insights.prefix(5)) { InsightRow(insight: $0) }
                }
            }

            if !report.topPlaces.isEmpty {
                Section("Частые места") {
                    ForEach(report.topPlaces) { place in
                        NavigationLink {
                            ExpenseListView(title: place.note, ids: place.ids)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.note)
                                        .lineLimit(1)
                                    Text(Fmt.count(place.count, "раз", "раза", "раз"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(report.currency.format(place.total.rounded(scale: 0)))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Три цифры под кольцом: в день, дни без трат и лимит (у идущего месяца) или число трат.
    private func overviewStats(_ report: StatsReport, days: Int) -> [MiniStat] {
        let perDay = (report.total / Decimal(days)).rounded(scale: 0)
        let quiet = StatsDetails.quietDays(report.expenses, in: report.interval)
        var items = [
            MiniStat(value: report.currency.format(perDay), label: "в день"),
            MiniStat(value: Fmt.count(quiet, "день", "дня", "дней"), label: "без трат"),
        ]
        if report.interval.holds(.now), period == .month, let limit = store.limitProgress() {
            items.append(MiniStat(value: Fmt.percent(limit.share), label: "лимита",
                                  color: limit.isOver ? Color.spendInk : limit.isNear ? Color.orange : nil))
        } else {
            items.append(MiniStat(value: "\(report.expenses.count)",
                                  label: Fmt.plural(report.expenses.count, "трата", "траты", "трат")))
        }
        return items
    }

    // MARK: Динамика

    @ViewBuilder
    private func trend(_ report: StatsReport) -> some View {
        if report.total == 0 {
            emptySection
        } else {
            let passed = report.buckets.filter { $0.date <= .now }
            let average = passed.isEmpty ? 0 : report.total.doubleValue / Double(passed.count)
            Section {
                TimelineChart(report: report, average: average)
                Text(timelineSummary(report, average: average))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } header: {
                Text(period == .month ? "По дням" : "По месяцам")
            }

            if period == .month,
               let forecast = StatsDetails.forecast(total: report.total, interval: report.interval) {
                Section("К концу месяца") {
                    ForecastCard(points: StatsDetails.cumulative(report.expenses, in: report.interval,
                                                                 currency: report.currency),
                                 forecast: forecast, interval: report.interval,
                                 limit: limitIn(report.currency), currency: report.currency)
                }
            }

            Section("По дням недели") {
                WeekdayChart(report: report)
                if let top = report.weekdays.max(by: { $0.total < $1.total }), top.total > 0 {
                    Text("Больше всего — по \(RuDate.weekdaysDative[top.weekday]).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                DayTimeBar(shares: StatsDetails.byDayTime(report.expenses, currency: report.currency))
            } header: {
                Text("Время суток")
            } footer: {
                Text("Утро — с 6 до 12, день — до 18, вечер — до полуночи. Время — когда трату записали.")
            }

            if !report.byPayment.isEmpty {
                Section("Чем платили") {
                    ForEach(report.byPayment) { item in
                        ShareRow(icon: Image(systemName: item.method.symbol)
                                     .font(.title3)
                                     .foregroundStyle(palette.accent)
                                     .accessibilityHidden(true),
                                 title: item.method.title,
                                 value: report.currency.format(item.total.rounded(scale: 0)),
                                 share: item.share, color: palette.accent)
                    }
                }
            }

            if report.byCurrency.count > 1 {
                Section("Где тратили") {
                    ForEach(report.byCurrency) { item in
                        ShareRow(icon: Text(item.currency.flag).font(.title2),
                                 title: item.currency.placeName,
                                 value: report.currency.format(item.total.rounded(scale: 0)),
                                 share: item.share, color: palette.accent)
                    }
                }
            }
        }
    }

    /// «В среднем 1 480 ₺ в день. Больше всего — 1 ноября: 9 500 ₺.»
    private func timelineSummary(_ report: StatsReport, average: Double) -> String {
        let currency = report.currency
        let unit = period == .month ? "в день" : "в месяц"
        var text = "В среднем \(currency.format(Decimal(average).rounded(scale: 0))) \(unit)."
        if let top = report.buckets.max(by: { $0.total < $1.total }), top.total > 0 {
            let when = period == .month ? RuDate.day(top.date) : "в \(RuDate.monthPrepositional(top.date))"
            text += " Больше всего — \(when): \(currency.format(Decimal(top.total).rounded(scale: 0)))."
        }
        return text
    }

    /// Лимит месяца в валюте итогов (по сегодняшнему курсу), если он задан.
    private func limitIn(_ currency: Currency) -> Decimal? {
        guard let limit = store.monthlyLimit else { return nil }
        guard limit.currency != currency else { return limit.amount }
        let rates = store.vault.rates
        return limit.amount / rates.rate(limit.currency) * rates.rate(currency)
    }

    // MARK: Календарь

    @ViewBuilder
    private func calendar(_ report: StatsReport) -> some View {
        if period == .month {
            calendarSection(report)
        } else {
            Section {
                Button("Показать календарь месяца") {
                    keepAnchor = true
                    period = .month
                }
            } footer: {
                Text("Календарь показывает один месяц.")
            }
        }
    }

    /// Календарь месяца: нажали на день — ниже его траты и «Добавить на этот день».
    private func calendarSection(_ report: StatsReport) -> some View {
        Section {
            SpendingCalendar(month: anchor, selectedDay: $selectedDay)
            if let day = selectedDay {
                let items = report.expenses.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
                    .sorted { $0.date > $1.date }
                DayHeader(day: day, items: items)
                ForEach(items) { expense in
                    Button { editing = expense } label: { ExpenseRow(expense: expense) }
                        .tint(Color.primary)
                }
                .onDelete { offsets in store.deleteExpenses(ids: offsets.map { items[$0].id }) }
                if items.isEmpty {
                    Text("В этот день трат нет.")
                        .foregroundStyle(.secondary)
                }
                Button { addingOn = PresetDay(date: day) } label: {
                    Label("Добавить на этот день", systemImage: "plus.circle")
                }
            }
        } header: {
            Text("Календарь")
        } footer: {
            if selectedDay == nil {
                Text("Чем ярче день, тем больше в нём потрачено. Нажмите на день — покажу его траты.")
            }
        }
    }

    // MARK: Сравнение

    @ViewBuilder
    private func compare(_ report: StatsReport, _ income: IncomeReport, _ previous: DateInterval?) -> some View {
        if let previous {
            let before = store.vault.expenses.filter { previous.holds($0.date) }
            let beforeTotal = before.total(in: report.currency)
            let changes = StatsDetails.categoryChanges(current: report.expenses, previous: before,
                                                       currency: report.currency)
            let moved = changes.filter { $0.delta != 0 }
            let same = changes.filter { $0.delta == 0 && $0.now > 0 }
            let maxDelta = moved.map { abs($0.delta) }.max() ?? 0
            Section {
                CompareHeadline(delta: report.total - beforeTotal, before: beforeTotal, currency: report.currency)
                ForEach(moved) { change in
                    CategoryChangeRow(change: change, category: store.category(for: change.categoryID),
                                      currency: report.currency, maxDelta: maxDelta)
                }
                if !same.isEmpty {
                    Text("Без изменений: " + same.map { store.category(for: $0.categoryID).name }.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(period == .month ? "С прошлым месяцем" : "С прошлым годом")
            } footer: {
                Text("\(spanText(report.interval, end: min(report.interval.end, .now))) против \(spanText(previous, end: previous.end)).")
            }
        }

        if !income.incomes.isEmpty {
            incomeSections(report, income)
        }

        if period == .month {
            // С первого месяца, где был доход: раньше доходов не записывали, и «остаток» там ничего не значит.
            let flows = Array(StatsDetails.monthFlows(expenses: store.vault.expenses, incomes: store.vault.incomes,
                                                      endingAt: min(report.interval.end.addingTimeInterval(-1), .now),
                                                      count: 6, currency: report.currency)
                .drop(while: { $0.income == 0 }))
            if !flows.isEmpty {
                Section {
                    LeftByMonthChart(flows: flows)
                } header: {
                    Text("Остаток по месяцам")
                } footer: {
                    Text("Доходы минус траты за каждый месяц. Пунктир — сколько обычно остаётся.")
                }
            }
        }
    }

    /// «1–26 ноября», «1 ноября», «2026».
    private func spanText(_ interval: DateInterval, end: Date) -> String {
        let calendar = Calendar.current
        let last = end.addingTimeInterval(-1)
        if period == .year {
            let year = calendar.component(.year, from: interval.start)
            let whole = calendar.dateInterval(of: .year, for: interval.start)?.end ?? interval.end
            return end < whole ? "\(year) по \(RuDate.day(last))" : "\(year)"
        }
        let first = calendar.component(.day, from: interval.start)
        let lastDay = calendar.component(.day, from: last)
        let month = RuDate.monthGenitive(interval.start)
        return first == lastDay ? "\(first) \(month)" : "\(first)–\(lastDay) \(month)"
    }

    private func incomeReport(_ report: StatsReport) -> IncomeReport {
        let previousStart = Calendar.current.date(byAdding: period.component, value: -1, to: report.interval.start)
        let previous = previousStart.flatMap { Calendar.current.dateInterval(of: period.component, for: $0) }
        return IncomeReport(all: store.vault.incomes, interval: report.interval, previous: previous,
                            currency: report.currency, source: { store.incomeSource(for: $0) })
    }

    /// Доходы периода: получено, потрачено, что осталось и откуда пришли деньги.
    @ViewBuilder
    private func incomeSections(_ report: StatsReport, _ income: IncomeReport) -> some View {
        let currency = report.currency
        let left = income.total - report.total
        Section("Доходы и остаток") {
            MoneyLine(title: "Получено", value: "+" + currency.format(income.total.rounded(scale: 0)), color: palette.accent)
            MoneyLine(title: "Потрачено", value: "−" + currency.format(report.total.rounded(scale: 0)), color: .spendInk)
            VStack(alignment: .leading, spacing: 4) {
                MoneyLine(title: left >= 0 ? "Осталось" : "Траты больше дохода",
                          value: currency.format(abs(left).rounded(scale: 0)),
                          color: left >= 0 ? palette.accent : .spendInk, big: true)
                if let saved = income.savedShare(spent: report.total), saved > 0 {
                    Text("Отложено \(Int((saved * 100).rounded()))% дохода")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let trend = income.trendText(periodWord: period == .month ? "прошлом месяце" : "прошлом году") {
                    Text(trend)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        Section("Откуда доходы") {
            ForEach(income.bySource) { item in
                NavigationLink {
                    IncomeListView(title: item.source.name, ids: item.ids)
                } label: {
                    ShareRow(icon: CategoryIcon(category: item.source), title: item.source.name,
                             value: currency.format(item.total.rounded(scale: 0)),
                             share: item.share, color: item.source.color)
                }
            }
            ForEach(income.incomes.prefix(5)) { item in
                Button { editingIncome = item } label: { IncomeRow(income: item, showDate: true) }
                    .tint(Color.primary)
            }
        }
    }

    // MARK: Переходы

    /// Переход из карточки «месяц закрыт» на вкладке «Траты».
    private func applyJump() {
        guard showsPicker, let jump = store.statsJump else { return }
        store.statsJump = nil
        if period != .month { keepAnchor = true }
        period = .month
        section = .overview
        anchor = jump
    }

    private func shift(_ value: Int) {
        if let next = Calendar.current.date(byAdding: period.component, value: value, to: anchor) {
            withAnimation { anchor = next }
        }
    }

    private func title(_ interval: DateInterval) -> String {
        period == .month
            ? RuDate.month(interval.start)
            : "\(Calendar.current.component(.year, from: interval.start))"
    }
}

// MARK: - Шапка «Итогов»

private struct PeriodNavigator: View {
    let title: String
    let canGoForward: Bool
    let onShift: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button { onShift(-1) } label: {
                Image(systemName: "chevron.left")
                    .fontWeight(.semibold)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Назад")
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button { onShift(1) } label: {
                Image(systemName: "chevron.right")
                    .fontWeight(.semibold)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Вперёд")
            .disabled(!canGoForward)
        }
        .buttonStyle(.borderless)
    }
}

/// «Обзор · Динамика · Календарь · Сравнение» — листаются вбок, если не помещаются.
private struct SectionPills: View {
    @Environment(\.palette) private var palette
    @Binding var selection: StatsSection

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StatsSection.allCases) { item in
                    let selected = item == selection
                    Button {
                        withAnimation(.snappy) { selection = item }
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(selected ? .bold : .semibold))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(selected ? palette.accent : Color(.secondarySystemGroupedBackground),
                                        in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Обзор

/// Маленькая плитка с цифрой: «1 480 ₺ · в день».
struct MiniStat: Identifiable {
    let value: String
    let label: String
    var color: Color?
    var id: String { label }
}

/// Плитки в ряд, всегда рядом: длинное число уменьшается, а не переносится.
struct MiniStatsRow: View {
    @Environment(\.palette) private var palette
    let items: [MiniStat]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.value)
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(item.color ?? Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(item.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(palette.background, in: .rect(cornerRadius: 12))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Категория: значок, название, сколько раз тратили, полоска, сумма и доля.
private struct CategoryShareRow: View {
    let item: CategoryTotal
    let currency: Currency
    /// Самая большая категория — её полоска во всю ширину.
    let top: Decimal

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(category: item.category)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.category.name)
                        .lineLimit(1)
                    Text("\(item.ids.count)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.14), in: .capsule)
                        .accessibilityLabel(Fmt.count(item.ids.count, "трата", "траты", "трат"))
                }
                ProgressView(value: top > 0 ? min(1, (item.total / top).doubleValue) : 0)
                    .tint(item.category.color)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(currency.format(item.total.rounded(scale: 0)))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(Fmt.percent(item.share))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .layoutPriority(1)
        }
        .padding(.vertical, 2)
    }
}

/// Кольцо категорий, в середине — сколько потрачено и за сколько дней.
private struct DonutChart: View {
    let report: StatsReport
    let days: Int

    var body: some View {
        Chart(report.byCategory) { item in
            SectorMark(angle: .value("Сумма", item.total.doubleValue),
                       innerRadius: .ratio(0.64), angularInset: 1.5)
                .cornerRadius(4)
                .foregroundStyle(item.category.color)
                .accessibilityLabel(item.category.name)
                .accessibilityValue(Fmt.percent(item.share))
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    let frame = geometry[plotFrame]
                    VStack(spacing: 2) {
                        Text(report.currency.format(report.total.rounded(scale: 0)))
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text("за \(Fmt.count(days, "день", "дня", "дней"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: frame.width * 0.56)
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .frame(height: 230)
        .padding(.vertical, 8)
    }
}

struct InsightRow: View {
    let insight: Insight

    var body: some View {
        Label {
            Text(insight.text)
        } icon: {
            Image(systemName: insight.symbol)
                .foregroundStyle(insight.color)
        }
    }
}

private struct ShareRow<Icon: View>: View {
    let icon: Icon
    let title: String
    let value: String
    let share: Double
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(title)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(value)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(Fmt.percent(share))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: share)
                    .tint(color)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Динамика

/// По дням месяца или по месяцам года; пунктир — сколько в среднем.
private struct TimelineChart: View {
    @Environment(\.palette) private var palette
    let report: StatsReport
    let average: Double

    var body: some View {
        Chart {
            ForEach(report.buckets) { bucket in
                BarMark(x: .value("Дата", bucket.date, unit: report.bucketUnit),
                        y: .value("Сумма", bucket.total))
                    .foregroundStyle(palette.accent)
                    .cornerRadius(3)
            }
            if average > 0 {
                RuleMark(y: .value("В среднем", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartXAxis {
            AxisMarks(values: report.period == .year ? .stride(by: .month) : .stride(by: .day, count: 7)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(axisLabel(date))
                    }
                }
            }
        }
        .chartYAxis { amountAxis() }
        .frame(height: 200)
        .padding(.vertical, 8)
    }

    /// Год: первая буква месяца. Месяц: число.
    private func axisLabel(_ date: Date) -> String {
        report.period == .year
            ? String(RuDate.monthNominative(date).prefix(1)).uppercased()
            : "\(Calendar.current.component(.day, from: date))"
    }
}

/// К концу месяца: сколько уже потрачено день за днём, пунктиром — куда идёт, оранжевым — лимит.
private struct ForecastCard: View {
    @Environment(\.palette) private var palette
    let points: [StatsDetails.DayTotal]
    let forecast: Decimal
    let interval: DateInterval
    let limit: Decimal?
    let currency: Currency

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("≈ \(currency.format(forecast))")
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(limit.map { forecast > $0 } == true ? Color.spendInk : Color.secondary)
            }
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("День", point.day, unit: .day),
                             y: .value("Потрачено", point.total.doubleValue))
                        .foregroundStyle(palette.accent.opacity(0.15))
                    LineMark(x: .value("День", point.day, unit: .day),
                             y: .value("Потрачено", point.total.doubleValue),
                             series: .value("Линия", "Потрачено"))
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                if let last = points.last, let end = lastDay {
                    LineMark(x: .value("День", last.day, unit: .day),
                             y: .value("Потрачено", last.total.doubleValue),
                             series: .value("Линия", "Прогноз"))
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 5]))
                    LineMark(x: .value("День", end, unit: .day),
                             y: .value("Потрачено", forecast.doubleValue),
                             series: .value("Линия", "Прогноз"))
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 5]))
                }
                if let limit {
                    RuleMark(y: .value("Лимит", limit.doubleValue))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(Color.orange)
                        .annotation(position: .top, alignment: .leading) {
                            Text("лимит")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.orange)
                        }
                }
            }
            .chartXScale(domain: interval.start...interval.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text("\(Calendar.current.component(.day, from: date))")
                        }
                    }
                }
            }
            .chartYAxis { amountAxis() }
            .frame(height: 180)
        }
        .padding(.vertical, 6)
    }

    /// Последний день месяца.
    private var lastDay: Date? {
        Calendar.current.date(byAdding: .day, value: -1, to: interval.end)
    }

    private var status: String {
        guard let limit else { return "если тратить как сейчас" }
        if forecast <= limit { return "если тратить как сейчас — в лимит укладываетесь" }
        return "если тратить как сейчас — лимит превысите на \(currency.format((forecast - limit).rounded(scale: 0)))"
    }
}

private struct WeekdayChart: View {
    @Environment(\.palette) private var palette
    let report: StatsReport

    var body: some View {
        let maxDay = report.weekdays.max { $0.total < $1.total }?.weekday
        Chart(report.weekdays) { day in
            BarMark(x: .value("День", day.title), y: .value("Сумма", day.total))
                .foregroundStyle(day.weekday == maxDay ? palette.accent : palette.accent.opacity(0.35))
                .cornerRadius(5)
        }
        .chartYAxis { amountAxis() }
        .frame(height: 170)
        .padding(.vertical, 8)
    }
}

/// Утро, день, вечер, ночь — одной полосой и подписями с долями.
private struct DayTimeBar: View {
    @Environment(\.palette) private var palette
    let shares: [StatsDetails.DayTimeShare]

    private func color(_ time: StatsDetails.DayTime) -> Color {
        switch time {
        case .morning: palette.accent.opacity(0.3)
        case .day: palette.accent.opacity(0.6)
        case .evening: palette.accent
        case .night: Color.primary.opacity(0.75)
        }
    }

    var body: some View {
        let visible = shares.filter { $0.share > 0 }
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                let gaps = CGFloat(max(0, visible.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(visible) { item in
                        Rectangle()
                            .fill(color(item.time))
                            .frame(width: max(2, (geo.size.width - gaps) * item.share))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                ForEach(shares) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(color(item.time))
                            .frame(width: 10, height: 10)
                        Text(item.time.title)
                        Spacer(minLength: 4)
                        Text(Fmt.percent(item.share))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.subheadline)
        }
        .padding(.vertical, 6)
    }
}

/// Ось сумм: три подписи без копеек.
private func amountAxis() -> some AxisContent {
    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
        AxisGridLine()
        AxisValueLabel {
            if let amount = value.as(Double.self) {
                Text(Fmt.number(Decimal(amount), minFraction: 0, maxFraction: 0))
            }
        }
    }
}

// MARK: - Сравнение

/// «+710 ₺ · на 2% больше».
private struct CompareHeadline: View {
    @Environment(\.palette) private var palette
    let delta: Decimal
    let before: Decimal
    let currency: Currency

    var body: some View {
        let up = delta > 0
        VStack(alignment: .leading, spacing: 2) {
            Text((up ? "+" : delta < 0 ? "−" : "") + currency.format(abs(delta).rounded(scale: 0)))
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(up ? Color.spendInk : palette.accent)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        guard before > 0 else { return "раньше трат не было" }
        let change = (delta / before).doubleValue
        if abs(change) < 0.005 { return "столько же" }
        return "на \(Fmt.percent(abs(change))) \(change > 0 ? "больше" : "меньше")"
    }
}

/// Категория с полоской от середины: вправо — потратили больше, влево — меньше.
private struct CategoryChangeRow: View {
    @Environment(\.palette) private var palette
    let change: StatsDetails.CategoryChange
    let category: ExpenseCategory
    let currency: Currency
    let maxDelta: Decimal

    private let half: CGFloat = 44

    var body: some View {
        let up = change.delta > 0
        let fraction = maxDelta > 0 ? CGFloat(min(1, (abs(change.delta) / maxDelta).doubleValue)) : 0
        HStack(spacing: 10) {
            CategoryIcon(category: category)
            Text(category.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                ZStack(alignment: .trailing) {
                    Color.clear
                    if !up {
                        Capsule().fill(palette.accent.opacity(0.55)).frame(width: max(3, half * fraction))
                    }
                }
                .frame(width: half)
                Rectangle()
                    .fill(Color.secondary.opacity(0.35))
                    .frame(width: 1.5, height: 16)
                ZStack(alignment: .leading) {
                    Color.clear
                    if up {
                        Capsule().fill(Color.spendInk.opacity(0.45)).frame(width: max(3, half * fraction))
                    }
                }
                .frame(width: half)
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 1) {
                Text((up ? "+" : "−") + currency.format(abs(change.delta).rounded(scale: 0)))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(up ? Color.spendInk : palette.accent)
                Text(change.change.map { (up ? "+" : "−") + Fmt.percent(abs($0)) } ?? "новое")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 72, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Сколько осталось от дохода в каждом месяце; пунктир — сколько обычно.
private struct LeftByMonthChart: View {
    @Environment(\.palette) private var palette
    let flows: [StatsDetails.MonthFlow]

    var body: some View {
        let last = flows.last?.month
        let withIncome = flows.filter { $0.income > 0 }
        let usual = withIncome.isEmpty ? 0 : withIncome.reduce(0.0) { $0 + $1.left.doubleValue } / Double(withIncome.count)
        Chart {
            ForEach(flows) { flow in
                BarMark(x: .value("Месяц", flow.month, unit: .month),
                        y: .value("Осталось", flow.left.doubleValue))
                    .foregroundStyle(flow.month == last ? palette.accent : palette.accent.opacity(0.35))
                    .cornerRadius(6)
            }
            if usual != 0 {
                RuleMark(y: .value("Обычно", usual))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(String(RuDate.monthNominative(date).prefix(3)).capitalized)
                    }
                }
            }
        }
        .chartYAxis { amountAxis() }
        .frame(height: 180)
        .padding(.vertical, 8)
    }
}

/// Итоги всех месяцев с переходом в любой из них.
struct MonthsHistoryView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let currency = store.displayCurrency
        let months = StatsReport.months(store.vault.expenses, currency: currency)
        let maxTotal = months.map(\.total).max() ?? 1
        List(months) { month in
            NavigationLink {
                StatsContent(period: .month, anchor: month.month, showsPicker: false)
                    .navigationTitle(RuDate.month(month.month, alwaysYear: true))
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(RuDate.month(month.month))
                            .fontWeight(.semibold)
                        Spacer(minLength: 0)
                        Text(currency.format(month.total.rounded(scale: 0)))
                            .monospacedDigit()
                    }
                    ProgressView(value: maxTotal > 0 ? (month.total / maxTotal).doubleValue : 0)
                        .accessibilityHidden(true)
                    Text(Fmt.count(month.count, "трата", "траты", "трат"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .warmListBackground()
        .overlay {
            if months.isEmpty {
                ContentUnavailableView("Пока нет итогов", systemImage: "calendar")
            }
        }
        .navigationTitle("Все месяцы")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// «Получено +1 200 $» — подпись слева, сумма справа своим цветом.
private struct MoneyLine: View {
    let title: String
    let value: String
    let color: Color
    var big = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(big ? .headline : .body)
            Spacer(minLength: 0)
            Text(value)
                .font(big ? .title2.weight(.bold) : .body.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}
