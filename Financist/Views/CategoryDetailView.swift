import Charts
import SwiftUI

/// Подробно о категории за период — из «Итогов»: сколько, сколько раз, средний чек, как к прошлому периоду,
/// по месяцам, где тратили и последние траты. Всё считается на iPhone.
struct CategoryDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.palette) private var palette
    let categoryID: UUID
    let period: StatsPeriod
    let interval: DateInterval
    @State private var viewing: Expense?

    var body: some View {
        let currency = store.displayCurrency
        let category = store.category(for: categoryID)
        let previous = StatsDetails.previousSpan(of: interval, component: period.component)
        let detail = StatsDetails.categoryDetail(categoryID, all: store.vault.expenses, interval: interval,
                                                 previous: previous, currency: currency)
        let periodTotal = store.vault.expenses.filter { interval.contains($0.date) }.total(in: currency)
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        CategoryIcon(category: category)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(category.name)
                                .font(.title3.weight(.bold))
                                .lineLimit(1)
                            if periodTotal > 0 {
                                Text("\(Fmt.percent((detail.total / periodTotal).doubleValue)) всех трат за \(periodWord)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text(currency.format(detail.total.rounded(scale: 0)))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    MiniStatsRow(items: [
                        MiniStat(value: "\(detail.count)", label: Fmt.plural(detail.count, "трата", "траты", "трат")),
                        MiniStat(value: currency.format(detail.averageCheck), label: "средний чек"),
                        changeStat(detail),
                    ])
                }
                .padding(.vertical, 6)
            }

            if period == .month, detail.months.contains(where: { $0.total > 0 }) {
                Section {
                    CategoryMonthsChart(months: detail.months, usual: detail.usualMonth, color: category.color)
                } header: {
                    Text("По месяцам")
                } footer: {
                    if let usual = detail.usualMonth {
                        Text("Обычно \(currency.format(usual.rounded(scale: 0))) в месяц — пунктир на графике.")
                    }
                }
            }

            if !detail.places.isEmpty {
                Section("Где тратили") {
                    let top = detail.places.first?.total ?? 0
                    ForEach(detail.places.prefix(6)) { place in
                        PlaceShareRow(place: place, currency: currency, top: top, color: category.color)
                    }
                }
            }

            if !detail.recent.isEmpty {
                Section("Последние траты") {
                    ForEach(detail.recent.prefix(5)) { expense in
                        Button { viewing = expense } label: { ExpenseRow(expense: expense, showDate: true) }
                            .tint(Color.primary)
                    }
                    if detail.recent.count > 5 {
                        NavigationLink {
                            ExpenseListView(title: category.name, ids: Set(detail.recent.map(\.id)))
                        } label: {
                            Text("Все \(Fmt.count(detail.count, "трата", "траты", "трат"))")
                        }
                    }
                }
            }
        }
        .warmListBackground()
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $viewing) { ExpenseDetailView(expense: $0) }
    }

    /// «ноябрь», «2026 год».
    private var periodWord: String {
        period == .month
            ? RuDate.monthNominative(interval.start)
            : "\(Calendar.current.component(.year, from: interval.start)) год"
    }

    /// «+38% к прошлому месяцу»; больше — мягким красным, меньше — акцентным.
    private func changeStat(_ detail: StatsDetails.CategoryDetail) -> MiniStat {
        let against = period == .month ? "к прошлому месяцу" : "к прошлому году"
        guard let change = detail.change else {
            return MiniStat(value: detail.total > 0 ? "новое" : "—", label: against)
        }
        if abs(change) < 0.005 { return MiniStat(value: "0%", label: against) }
        return MiniStat(value: (change > 0 ? "+" : "−") + Fmt.percent(abs(change)), label: against,
                        color: change > 0 ? Color.spendInk : palette.accent)
    }
}

/// Категория по месяцам: этот месяц — цветом категории, остальные бледнее; пунктир — сколько обычно.
private struct CategoryMonthsChart: View {
    let months: [StatsDetails.MonthSum]
    let usual: Decimal?
    let color: Color

    var body: some View {
        let last = months.last?.month
        Chart {
            ForEach(months) { item in
                BarMark(x: .value("Месяц", item.month, unit: .month),
                        y: .value("Сумма", item.total.doubleValue))
                    .foregroundStyle(item.month == last ? color : color.opacity(0.3))
                    .cornerRadius(6)
            }
            if let usual {
                RuleMark(y: .value("Обычно", usual.doubleValue))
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
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(Fmt.number(Decimal(amount), minFraction: 0, maxFraction: 0))
                    }
                }
            }
        }
        .frame(height: 170)
        .padding(.vertical, 8)
    }
}

/// Место в категории: название, сколько раз, полоска и сумма.
private struct PlaceShareRow: View {
    let place: StatsDetails.PlaceSum
    let currency: Currency
    let top: Decimal
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(place.note)
                        .lineLimit(1)
                    Text(Fmt.count(place.count, "раз", "раза", "раз"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: top > 0 ? min(1, (place.total / top).doubleValue) : 0)
                    .tint(color)
                    .accessibilityHidden(true)
            }
            Text(currency.format(place.total.rounded(scale: 0)))
                .fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
