import Foundation

/// Доход: пенсия, аренда, подработка. Хранится отдельно от трат — траты, лимит, итоги трат и «Недавние»
/// его не видят. Источник — своя категория дохода (`Vault.incomeSources`), их можно добавлять и править.
struct Income: Identifiable, Codable, Hashable {
    var id = UUID()
    var date: Date
    var amount: Decimal
    var currency: Currency
    var sourceID: UUID
    var note: String = ""
    /// Снимок курсов на день дохода (единиц валюты за 1 USD) — как у трат.
    var rates: [Currency: Decimal]
    /// Курс пока примерный: курсы этого дня ещё не загружены. Как только загрузятся — пересчитается сам.
    var ratesPending = false

    func rate(_ currency: Currency) -> Decimal {
        if currency == .base { return 1 }
        return rates[currency] ?? Currency.fallbackPerUSD[currency] ?? 1
    }

    func amount(in target: Currency) -> Decimal {
        target == currency ? amount : amount / rate(currency) * rate(target)
    }
}

extension Income {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        amount = try c.decode(Decimal.self, forKey: .amount)
        currency = try c.decode(Currency.self, forKey: .currency)
        sourceID = try c.decode(UUID.self, forKey: .sourceID)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        rates = try c.decodeRates(forKey: .rates) ?? [:]
        ratesPending = try c.decodeIfPresent(Bool.self, forKey: .ratesPending) ?? false
    }
}

extension Sequence where Element == Income {
    func total(in currency: Currency) -> Decimal {
        reduce(Decimal(0)) { $0 + $1.amount(in: currency) }
    }
}

extension ExpenseCategory {
    /// Источники дохода для нового телефона. Свои («Аренда (Турция)», «Аренда (ОАЭ)», «АС»…) добавляются
    /// в Настройках или прямо при вводе дохода.
    static let incomeDefaults: [ExpenseCategory] = [
        .init(name: "Пенсия", symbol: "building.columns.fill", colorName: "green"),
        .init(name: "Аренда", symbol: "house.fill", colorName: "teal"),
        .init(name: "Зарплата", symbol: "briefcase.fill", colorName: "blue"),
        .init(name: "Другое", symbol: "ellipsis.circle.fill", colorName: "gray"),
    ]
}

/// Примерный баланс: доходы минус траты с первого записанного дохода — раньше доходов не было, и траты
/// до этого дня баланс не портят. Каждая сумма — по курсу своего дня.
struct BalanceSummary: Equatable {
    let since: Date
    let income: Decimal
    let spent: Decimal
    var balance: Decimal { income - spent }

    init?(incomes: [Income], expenses: [Expense], currency: Currency) {
        guard let first = incomes.map(\.date).min() else { return nil }
        let start = Calendar.current.startOfDay(for: first)
        since = start
        income = incomes.total(in: currency)
        spent = expenses.filter { $0.date >= start }.total(in: currency)
    }
}

/// Доходы за месяц или год в «Итогах»: сколько получено, откуда и что осталось после трат.
struct IncomeReport {
    struct SourceTotal: Identifiable {
        let source: ExpenseCategory
        let total: Decimal
        let share: Double
        let ids: Set<UUID>
        var id: UUID { source.id }
    }

    let incomes: [Income]
    let total: Decimal
    /// Доход прошлого такого же периода — для сравнения.
    let previousTotal: Decimal
    let bySource: [SourceTotal]

    init(all: [Income], interval: DateInterval, previous: DateInterval?, currency: Currency,
         source: (UUID) -> ExpenseCategory) {
        let items = all.filter { $0.date >= interval.start && $0.date < interval.end }.sorted { $0.date > $1.date }
        incomes = items
        let sum = items.total(in: currency)
        total = sum
        previousTotal = previous.map { p in all.filter { $0.date >= p.start && $0.date < p.end }.total(in: currency) } ?? 0
        bySource = Dictionary(grouping: items, by: \.sourceID)
            .map { id, group in
                let t = group.total(in: currency)
                return SourceTotal(source: source(id), total: t, share: sum > 0 ? (t / sum).doubleValue : 0,
                                   ids: Set(group.map(\.id)))
            }
            .sorted { $0.total > $1.total }
    }

    /// Какая часть дохода осталась после трат: 0,23 — отложено 23%. nil — дохода нет.
    func savedShare(spent: Decimal) -> Double? {
        total > 0 ? ((total - spent) / total).doubleValue : nil
    }

    /// «Доход на 12% больше, чем в прошлом месяце» — только если прошлый период был.
    func trendText(periodWord: String) -> String? {
        guard previousTotal > 0, total > 0 else { return nil }
        let change = ((total - previousTotal) / previousTotal).doubleValue
        let percent = Int((abs(change) * 100).rounded())
        guard percent >= 1 else { return "Доход как в \(periodWord)" }
        return "Доход на \(percent)% \(change > 0 ? "больше" : "меньше"), чем в \(periodWord)"
    }
}
