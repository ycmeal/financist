import Foundation

extension DateInterval {
    /// Попадает ли дата в период: начало входит, конец — уже нет. Трата ровно в 00:00 1-го числа —
    /// в новом месяце, а не в обоих сразу (`contains` считает и конец).
    func holds(_ date: Date) -> Bool {
        date >= start && date < end
    }
}

/// Расчёты для разделов «Итогов»: динамика, прогноз, время суток, сравнение, подробно о категории.
/// Всё считается на iPhone, ничего никуда не отправляется. Без SwiftUI — чтобы проверялось тестами.
enum StatsDetails {
    // MARK: Дни

    /// Сколько дней периода уже прошло: у незаконченного — по сегодня включительно, у прошедшего — все.
    static func elapsedDays(_ interval: DateInterval, now: Date = .now, calendar: Calendar = .current) -> Int {
        let end = min(interval.end, now)
        guard end > interval.start else { return 1 }
        let startDay = calendar.startOfDay(for: interval.start)
        let lastDay = calendar.startOfDay(for: end.addingTimeInterval(-1))
        let days = (calendar.dateComponents([.day], from: startDay, to: lastDay).day ?? 0) + 1
        return max(1, days)
    }

    /// Дни без трат среди уже прошедших.
    static func quietDays(_ expenses: [Expense], in interval: DateInterval, now: Date = .now,
                          calendar: Calendar = .current) -> Int {
        let spentDays = Set(expenses.filter { interval.holds($0.date) }.map { calendar.startOfDay(for: $0.date) })
        return max(0, elapsedDays(interval, now: now, calendar: calendar) - spentDays.count)
    }

    /// С чем сравнивать. Закончившийся период — со всем прошлым целиком (ноябрь — со всем октябрём,
    /// с 31-м числом). Идущий — с теми же днями прошлого: 1–26 ноября против 1–26 октября.
    /// Дни отсчитываются календарём, а не секундами: длина месяцев и переход на летнее время не сбивают.
    static func previousSpan(of interval: DateInterval, component: Calendar.Component, now: Date = .now,
                             calendar: Calendar = .current) -> DateInterval? {
        guard now > interval.start,
              let previousStart = calendar.date(byAdding: component, value: -1, to: interval.start),
              let whole = calendar.dateInterval(of: component, for: previousStart)
        else { return nil }
        guard now < interval.end else { return whole }
        let elapsed = calendar.dateComponents([.month, .day, .hour, .minute, .second], from: interval.start, to: now)
        guard let end = calendar.date(byAdding: elapsed, to: whole.start) else { return nil }
        let capped = min(end, whole.end)
        return capped > whole.start ? DateInterval(start: whole.start, end: capped) : nil
    }

    // MARK: Прогноз к концу месяца

    struct DayTotal: Identifiable {
        let day: Date
        let total: Decimal
        var id: Date { day }
    }

    /// Накопленные траты по дням: сколько всего потрачено к концу каждого прошедшего дня.
    static func cumulative(_ expenses: [Expense], in interval: DateInterval, currency: Currency, now: Date = .now,
                           calendar: Calendar = .current) -> [DayTotal] {
        let perDay = Dictionary(grouping: expenses.filter { interval.holds($0.date) }) { calendar.startOfDay(for: $0.date) }
        var result: [DayTotal] = []
        var running: Decimal = 0
        var day = calendar.startOfDay(for: interval.start)
        let last = min(interval.end, now)
        while day < last {
            running += (perDay[day] ?? []).total(in: currency)
            result.append(DayTotal(day: day, total: running))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// Сколько выйдет к концу месяца, если тратить как сейчас. Только для идущего месяца и не в первые два дня:
    /// по одному дню прогноз ничего не значит.
    static func forecast(total: Decimal, interval: DateInterval, now: Date = .now, calendar: Calendar = .current) -> Decimal? {
        guard interval.holds(now) else { return nil }
        let elapsed = elapsedDays(interval, now: now, calendar: calendar)
        let all = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 30
        guard elapsed >= 3, all > elapsed else { return nil }
        return (total / Decimal(elapsed) * Decimal(all)).rounded(scale: 0)
    }

    // MARK: Время суток

    enum DayTime: Int, CaseIterable, Identifiable {
        case morning, day, evening, night

        var id: Self { self }

        var title: String {
            switch self {
            case .morning: "Утро"
            case .day: "День"
            case .evening: "Вечер"
            case .night: "Ночь"
            }
        }

        /// Утро 6–12, день 12–18, вечер 18–24, ночь 0–6.
        init(hour: Int) {
            switch hour {
            case 6..<12: self = .morning
            case 12..<18: self = .day
            case 18..<24: self = .evening
            default: self = .night
            }
        }
    }

    struct DayTimeShare: Identifiable {
        let time: DayTime
        let total: Decimal
        let share: Double
        var id: DayTime { time }
    }

    /// Когда тратите: доли утра, дня, вечера и ночи. Время — то, когда трату записали.
    static func byDayTime(_ expenses: [Expense], currency: Currency, calendar: Calendar = .current) -> [DayTimeShare] {
        let sum = expenses.total(in: currency)
        let groups = Dictionary(grouping: expenses) { DayTime(hour: calendar.component(.hour, from: $0.date)) }
        return DayTime.allCases.map { time in
            let total = (groups[time] ?? []).total(in: currency)
            return DayTimeShare(time: time, total: total, share: sum > 0 ? (total / sum).doubleValue : 0)
        }
    }

    // MARK: Сравнение

    struct CategoryChange: Identifiable {
        let categoryID: UUID
        let now: Decimal
        let before: Decimal
        var delta: Decimal { now - before }
        /// +0,38 — на 38% больше. nil — раньше трат в категории не было.
        var change: Double? { before > 0 ? (delta / before).doubleValue : nil }
        var id: UUID { categoryID }
    }

    /// Что выросло и что упало: от самых больших изменений к маленьким.
    static func categoryChanges(current: [Expense], previous: [Expense], currency: Currency) -> [CategoryChange] {
        let now = Dictionary(grouping: current, by: \.categoryID).mapValues { $0.total(in: currency) }
        let before = Dictionary(grouping: previous, by: \.categoryID).mapValues { $0.total(in: currency) }
        return Set(now.keys).union(before.keys)
            .map { CategoryChange(categoryID: $0, now: now[$0] ?? 0, before: before[$0] ?? 0) }
            .sorted { abs($0.delta) != abs($1.delta) ? abs($0.delta) > abs($1.delta) : $0.now > $1.now }
    }

    struct MonthFlow: Identifiable {
        let month: Date
        let spent: Decimal
        let income: Decimal
        var left: Decimal { income - spent }
        var id: Date { month }
    }

    /// Траты и доходы по месяцам: `count` месяцев, последний — месяц `anchor`.
    static func monthFlows(expenses: [Expense], incomes: [Income], endingAt anchor: Date, count: Int,
                           currency: Currency, calendar: Calendar = .current) -> [MonthFlow] {
        guard let last = calendar.dateInterval(of: .month, for: anchor) else { return [] }
        return (0..<count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .month, value: -back, to: last.start),
                  let month = calendar.dateInterval(of: .month, for: start)
            else { return nil }
            return MonthFlow(month: month.start,
                             spent: expenses.filter { month.holds($0.date) }.total(in: currency),
                             income: incomes.filter { month.holds($0.date) }.total(in: currency))
        }
    }

    // MARK: Категория подробно

    struct PlaceSum: Identifiable {
        let note: String
        let count: Int
        let total: Decimal
        var id: String { note }
    }

    struct MonthSum: Identifiable {
        let month: Date
        let total: Decimal
        var id: Date { month }
    }

    struct CategoryDetail {
        let total: Decimal
        let count: Int
        /// Средний чек — средняя сумма одной траты.
        let averageCheck: Decimal
        /// Тот же отрезок прошлого периода.
        let before: Decimal
        let places: [PlaceSum]
        let months: [MonthSum]
        let recent: [Expense]

        var change: Double? { before > 0 ? ((total - before) / before).doubleValue : nil }
        /// Обычно в месяц — среднее по месяцам графика, где были траты.
        var usualMonth: Decimal? {
            let spent = months.filter { $0.total > 0 }
            guard spent.count >= 2 else { return nil }
            return spent.reduce(Decimal(0)) { $0 + $1.total } / Decimal(spent.count)
        }
    }

    /// Всё о категории за период: сумма, сколько раз, средний чек, где тратили, по месяцам, последние траты.
    static func categoryDetail(_ categoryID: UUID, all: [Expense], interval: DateInterval, previous: DateInterval?,
                               currency: Currency, months monthCount: Int = 6, now: Date = .now,
                               calendar: Calendar = .current) -> CategoryDetail {
        let mine = all.filter { $0.categoryID == categoryID }
        let items = mine.filter { interval.holds($0.date) }.sorted { $0.date > $1.date }
        let total = items.total(in: currency)
        let before = previous.map { span in mine.filter { span.holds($0.date) }.total(in: currency) } ?? 0

        let places = Dictionary(grouping: items.filter { !SuggestionEngine.key($0.note).isEmpty }) {
            SuggestionEngine.key($0.note)
        }
        .values
        .map { group in PlaceSum(note: group[0].note, count: group.count, total: group.total(in: currency)) }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.note < $1.note }

        let anchor = min(interval.end.addingTimeInterval(-1), now)
        let months = monthFlows(expenses: mine, incomes: [], endingAt: anchor, count: monthCount,
                                currency: currency, calendar: calendar)
            .map { MonthSum(month: $0.month, total: $0.spent) }

        return CategoryDetail(total: total, count: items.count,
                              averageCheck: items.isEmpty ? 0 : (total / Decimal(items.count)).rounded(scale: 0),
                              before: before, places: places, months: months, recent: items)
    }

    // MARK: Числа покороче

    /// Для клеток календаря: «980», «1,4к», «9,5к», «12к», а для сумов — «1,3м», «13м».
    static func compact(_ value: Decimal) -> String {
        let whole = value.rounded(scale: 0)
        guard whole >= 1000 else { return Fmt.number(whole, minFraction: 0, maxFraction: 0) }
        /// Одна цифра после запятой, пока число меньше 10; nil — если после округления вышла тысяча.
        func short(_ amount: Decimal, _ suffix: String) -> String? {
            let digits = amount >= 10 ? 0 : 1
            let rounded = amount.rounded(scale: digits)
            guard rounded < 1000 else { return nil }
            return Fmt.number(rounded, minFraction: 0, maxFraction: digits, grouping: false) + suffix
        }
        return short(whole / 1000, "к") ?? short(whole / 1_000_000, "м")
            ?? Fmt.number((whole / 1_000_000).rounded(scale: 0), minFraction: 0, maxFraction: 0) + "м"
    }
}
