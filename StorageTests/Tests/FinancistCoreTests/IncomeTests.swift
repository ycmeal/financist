import Foundation
import XCTest
@testable import FinancistCore

/// Доходы: сохраняются, старые файлы читаются без потерь, перенос не задваивает и не воскрешает удалённое,
/// баланс считается с первого дохода.
final class IncomeTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("income-\(UUID().uuidString)", isDirectory: true)
        TestEnvironment.directory = root.appendingPathComponent("Financist", isDirectory: true)
        KeyStore.stored = nil
        KeyStore.mode = .normal
        UIApplication.shared.isProtectedDataAvailable = true
        RatesService.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    @MainActor
    private func launch() -> AppStore {
        let store = AppStore()
        store.loadIfNeeded()
        return store
    }

    @MainActor
    func testIncomeAndOwnSourcesAreSavedNextToExpenses() async throws {
        let store = launch()
        let groceries = try XCTUnwrap(store.vault.categories.first { $0.name == "Продукты" })
        store.addExpense(amount: 100, currency: .lira, categoryID: groceries.id, note: "Migros", date: .now)
        let rentTR = ExpenseCategory(name: "Аренда (Турция)", symbol: "house.fill", colorName: "teal")
        store.upsertIncomeSource(rentTR)
        store.addIncome(amount: 25_000, currency: .lira, sourceID: rentTR.id, note: " Октябрь ", date: .now)

        let reopened = launch()
        XCTAssertEqual(reopened.vault.expenses.count, 1, "Expenses untouched")
        XCTAssertEqual(reopened.vault.incomes.count, 1)
        XCTAssertEqual(reopened.vault.incomes.first?.note, "Октябрь")
        XCTAssertEqual(reopened.incomeSource(for: rentTR.id).name, "Аренда (Турция)")
        XCTAssertEqual(reopened.vault.schemaVersion, 5)
        XCTAssertEqual(reopened.spentThisMonth(in: .lira), 100, "Income is not spending")
        XCTAssertEqual(reopened.earnedThisMonth(in: .lira), 25_000)
    }

    func testFileFromBeforeIncomesOpensWithDefaultSources() throws {
        let json = """
        {"schemaVersion":4,"expenses":[{"id":"\(UUID().uuidString)","date":800000000,"amount":10,"currency":"TRY",
        "categoryID":"\(UUID().uuidString)","note":"Old","rates":{}}]}
        """
        let vault = try JSONDecoder().decode(Vault.self, from: Data(json.utf8))
        XCTAssertEqual(vault.expenses.count, 1)
        XCTAssertTrue(vault.incomes.isEmpty)
        XCTAssertEqual(vault.incomeSources.map(\.name), ExpenseCategory.incomeDefaults.map(\.name))
    }

    func testBalanceCountsFromTheFirstIncomeAtEachDaysRate() throws {
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let source = UUID(), category = UUID()
        let rates: [Currency: Decimal] = [.usd: 1, .lira: 50]
        let expenses = [
            Expense(date: start - 10 * day, amount: 999, currency: .usd, categoryID: category, note: "Before", rates: rates),
            Expense(date: start + day, amount: 500, currency: .lira, categoryID: category, note: "After", rates: rates),
        ]
        let incomes = [Income(date: start, amount: 100, currency: .usd, sourceID: source, rates: rates)]
        XCTAssertNil(BalanceSummary(incomes: [], expenses: expenses, currency: .usd), "No incomes — no balance")
        let summary = try XCTUnwrap(BalanceSummary(incomes: incomes, expenses: expenses, currency: .usd))
        XCTAssertEqual(summary.income, 100)
        XCTAssertEqual(summary.spent, 10, "500 ₺ at 50 = 10 $; the expense before the first income is not counted")
        XCTAssertEqual(summary.balance, 90)
    }

    func testTransferAddsIncomesMapsSourcesAndKeepsDeletedOnesDeleted() throws {
        var here = Vault()
        here.expenses = [Expense(date: .now, amount: 1, currency: .lira, categoryID: here.categories[0].id, note: "A", rates: [:])]
        let pension = try XCTUnwrap(here.incomeSources.first { $0.name == "Пенсия" })
        let kept = Income(date: .now, amount: 1, currency: .rub, sourceID: pension.id, rates: [:])
        let deleted = Income(date: .now, amount: 2, currency: .rub, sourceID: pension.id, rates: [:])
        here.incomes = [kept]
        here.removedIncomeIDs = [deleted.id]

        var other = Vault()
        let otherPension = try XCTUnwrap(other.incomeSources.first { $0.name == "Пенсия" })
        let uae = ExpenseCategory(name: "Аренда (ОАЭ)", symbol: "house.fill", colorName: "orange")
        other.incomeSources.append(uae)
        let fromUAE = Income(date: .now, amount: 3, currency: .aed, sourceID: uae.id, rates: [:])
        let pensionThere = Income(date: .now, amount: 4, currency: .rub, sourceID: otherPension.id, rates: [:])
        other.incomes = [kept, deleted, fromUAE, pensionThere]

        _ = here.merge(other)
        XCTAssertEqual(Set(here.incomes.map(\.id)), [kept.id, fromUAE.id, pensionThere.id], "No duplicates, deleted stays deleted")
        XCTAssertEqual(here.incomes.first { $0.id == pensionThere.id }?.sourceID, pension.id, "Same-name source is merged")
        XCTAssertTrue(here.incomeSources.contains { $0.id == uae.id })
        XCTAssertEqual(here.incomeSources.filter { $0.name == "Пенсия" }.count, 1)
    }

    func testPhoneWithOnlyIncomesIsNotReplacedByTheFile() {
        var here = Vault()
        let mine = Income(date: .now, amount: 5, currency: .usd, sourceID: here.incomeSources[0].id, rates: [:])
        here.incomes = [mine]
        var other = Vault()
        other.expenses = [Expense(date: .now, amount: 1, currency: .lira, categoryID: other.categories[0].id, note: "B", rates: [:])]
        _ = here.merge(other)
        XCTAssertTrue(here.incomes.contains { $0.id == mine.id })
        XCTAssertEqual(here.expenses.count, 1)
    }

    @MainActor
    func testDeletingASourceMovesItsIncomesToOther() async throws {
        let store = launch()
        let rent = try XCTUnwrap(store.vault.incomeSources.first { $0.name == "Аренда" })
        let income = store.addIncome(amount: 7, currency: .usd, sourceID: rent.id, note: "", date: .now)
        store.deleteIncomeSources(ids: [rent.id])
        let moved = try XCTUnwrap(store.vault.incomes.first { $0.id == income.id })
        XCTAssertEqual(store.incomeSource(for: moved.sourceID).name, ExpenseCategory.otherName)
        store.deleteIncome(id: income.id)
        XCTAssertTrue(store.vault.incomes.isEmpty)
        XCTAssertTrue(store.vault.removedIncomeIDs.contains(income.id))
    }
}
