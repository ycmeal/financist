import Foundation
import XCTest
@testable import FinancistCore

/// «Быстрая трата» from the system window (back tap, Action button, Siri): it only writes, checks
/// everything that comes in as foreign data, and with the Face ID lock on shows nothing from the history.
final class QuickAddTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("quick-\(UUID().uuidString)", isDirectory: true)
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
    private func category(_ name: String, in store: AppStore) throws -> ExpenseCategory {
        try XCTUnwrap(store.vault.categories.first { $0.name == name })
    }

    private func snapshot() -> [String: Data] {
        let dir = TestEnvironment.directory
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var result: [String: Data] = [:]
        for file in files { result[file.lastPathComponent] = try? Data(contentsOf: file) }
        return result
    }

    // MARK: Amount

    func testAmountIsRoundedToTheCurrency() {
        XCTAssertEqual(QuickAdd.amount(0.1, currency: .lira), Decimal(string: "0.1"), "No binary tail")
        XCTAssertEqual(QuickAdd.amount(12.345, currency: .lira), Decimal(string: "12.35"))
        XCTAssertEqual(QuickAdd.amount(250, currency: .lira), 250)
        XCTAssertEqual(QuickAdd.amount(15000.7, currency: .uzs), 15001, "No fractions for sum")
        XCTAssertEqual(QuickAdd.amount(999_999_999, currency: .usd), 999_999_999)
    }

    func testNotAnAmount() {
        for value in [0, -5, 0.001, .nan, .infinity, -.infinity, 1_000_000_000, 1e300] {
            XCTAssertNil(QuickAdd.amount(value, currency: .lira), "\(value)")
        }
        XCTAssertNil(QuickAdd.amount(0.4, currency: .uzs), "Rounds to zero sum")
    }

    // MARK: Choice ids from iOS or from someone else's shortcut

    func testChoiceIDRoundTrip() {
        let id = UUID()
        XCTAssertEqual(QuickAdd.Choice(id: QuickAdd.Choice(categoryID: id).id), QuickAdd.Choice(categoryID: id))
        let place = QuickAdd.Choice(categoryID: id, note: "Kasap | Ali")
        XCTAssertEqual(QuickAdd.Choice(id: place.id), place, "A bar inside the place name is kept")
    }

    func testForeignChoiceIDsAreRejected() {
        let id = UUID().uuidString
        let bad = [
            "", "c", "c|", "c|not-a-uuid", "c|\(id)|extra", "x|\(id)", "p|\(id)", "p|\(id)|", "p|\(id)|   ",
            "p|\(id)|Line\nbreak", "p|\(id)|Tab\there", "p|\(id)|\u{202E}reversed", "p|\(id)|se\u{2028}p",
            "p|\(id)|Mig\u{2066}ros", "p|\(id)|Mig\u{0}ros",
            "p|\(id)|" + String(repeating: "a", count: QuickAdd.maxPlaceLength + 1),
        ]
        for text in bad {
            XCTAssertNil(QuickAdd.Choice(id: text), text.debugDescription)
        }
        XCTAssertEqual(QuickAdd.Choice(id: "p|\(id)|  Migros ")?.note, "Migros", "Trimmed")
        XCTAssertEqual(QuickAdd.Choice(id: "p|\(id)|Дом 👨‍👩‍👧")?.note, "Дом 👨‍👩‍👧", "Emoji made of several parts are fine")
    }

    @MainActor
    func testEveryOfferedChoiceCanBeChosen() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        let long = String(repeating: "Очень длинное название ", count: 4)
        store.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: long, date: .now)
        store.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: "Дом 👨‍👩‍👧", date: .now)
        for query in ["", "о", "дом", "очень", "прод", "миг"] {
            for choice in store.quickChoices(matching: query) {
                XCTAssertEqual(QuickAdd.Choice(id: choice.id), choice, "\(query): \(choice.note)")
            }
        }
        XCTAssertTrue(store.quickChoices(matching: "дом").contains(QuickAdd.Choice(categoryID: food.id, note: "Дом 👨‍👩‍👧")))
        XCTAssertFalse(store.quickChoices(matching: "прод").contains { $0.note == "Продукты" },
                       "No «Продукты · Продукты» next to the category itself")
    }

    // MARK: The «На что?» list

    @MainActor
    func testEmptyListIsOwnPlacesThenCategories() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        let health = try category("Здоровье", in: store)
        store.addExpense(amount: 100, currency: .lira, categoryID: food.id, note: "Kasap Ali", date: .now)
        store.addExpense(amount: 50, currency: .lira, categoryID: health.id, note: "Nur Eczanesi", date: .now)
        store.addExpense(amount: 70, currency: .lira, categoryID: health.id, note: "Nur Eczanesi", date: .now)

        let list = store.quickChoices(matching: "")
        XCTAssertEqual(list.first, QuickAdd.Choice(categoryID: health.id, note: "Nur Eczanesi"), "Most frequent place first")
        XCTAssertEqual(list.filter { $0.note.isEmpty }.count, store.vault.categories.count, "Every category is there")
        XCTAssertEqual(list.first { $0.note.isEmpty }?.categoryID, health.id, "Categories by usage")
    }

    @MainActor
    func testTypingSuggestsCategoriesAndPlaces() throws {
        let store = launch()
        let food = try category("Продукты", in: store)

        XCTAssertEqual(store.quickChoices(matching: "прод").first, QuickAdd.Choice(categoryID: food.id))
        XCTAssertEqual(store.quickChoices(matching: "prod").first, QuickAdd.Choice(categoryID: food.id), "Latin too")
        XCTAssertTrue(store.quickChoices(matching: "миг").contains(QuickAdd.Choice(categoryID: food.id, note: "Migros")))
        XCTAssertEqual(store.quickChoices(matching: "Migros").first, QuickAdd.Choice(categoryID: food.id, note: "Migros"),
                       "The full name is offered too")
        XCTAssertEqual(store.quickChoices(matching: "мигрос").first, QuickAdd.Choice(categoryID: food.id, note: "Migros"))
        XCTAssertLessThanOrEqual(store.quickChoices(matching: "а").count, QuickAdd.searchLimit)
    }

    @MainActor
    func testFaceIDLockDoesNotHideOwnPlaces() throws {
        let store = launch()
        let health = try category("Здоровье", in: store)
        store.addExpense(amount: 100, currency: .lira, categoryID: health.id, note: "Dr. Qwertz", date: .now)
        let open = store.quickChoices(matching: "")
        store.lockEnabled = true

        XCTAssertEqual(store.quickChoices(matching: ""), open, "The same list with the lock on")
        XCTAssertEqual(open.first, QuickAdd.Choice(categoryID: health.id, note: "Dr. Qwertz"), "Own places on top")
        XCTAssertTrue(store.quickChoices(matching: "qwertz").contains(QuickAdd.Choice(categoryID: health.id, note: "Dr. Qwertz")))
        let typed = try store.quickAdd(amount: 50, choiceID: "p|\(health.id.uuidString)|dr qwertz", currency: .lira)
        XCTAssertEqual(typed.note, "Dr. Qwertz", "Written the usual way")
    }

    @MainActor
    func testCardOrCashAsAnswered() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        store.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: "Pazar", date: .now, payment: .cash)
        let pazar = QuickAdd.Choice(categoryID: food.id, note: "Pazar").id

        XCTAssertEqual(try store.quickAdd(amount: 20, choiceID: pazar, currency: nil, payment: .card).payment, .card,
                       "The answer wins over the last time there")
        XCTAssertEqual(store.vault.lastPayment, .card, "And becomes the default for the input screen")
        XCTAssertEqual(try store.quickAdd(amount: 20, choiceID: pazar, currency: nil).payment, .card,
                       "A shortcut without the question: as paid there last time")
    }

    @MainActor
    func testNothingIsServedAfterThePhoneLocks() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        store.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: "Kasap Ali", date: .now)
        UIApplication.shared.isProtectedDataAvailable = false
        XCTAssertEqual(store.loadState, .ready, "Still open in memory")
        XCTAssertTrue(store.quickChoices(matching: "").isEmpty)
        XCTAssertThrowsError(try store.quickAdd(amount: 10, choiceID: QuickAdd.Choice(categoryID: food.id).id, currency: nil)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .notReady)
        }
        XCTAssertEqual(store.vault.expenses.count, 1)
    }

    @MainActor
    func testNoListWhileThePhoneIsLocked() {
        UIApplication.shared.isProtectedDataAvailable = false
        KeyStore.mode = .locked
        XCTAssertTrue(AppStore().quickChoices(matching: "").isEmpty)
    }

    // MARK: Writing

    @MainActor
    func testQuickExpenseIsSavedLikeFromTheInputScreen() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        store.addExpense(amount: 10, currency: .usd, categoryID: food.id, note: "Pazar", date: .now, payment: .cash)
        store.addExpense(amount: 10, currency: .eur, categoryID: food.id, note: "", date: .now, payment: .card)

        let place = try store.quickAdd(amount: 120.5, choiceID: "p|\(food.id.uuidString)|пазар", currency: .lira)
        XCTAssertEqual(place.note, "Pazar", "Written the usual way")
        XCTAssertEqual(place.payment, .cash, "Paid there in cash last time")
        XCTAssertEqual(place.amount, Decimal(string: "120.5"))
        XCTAssertEqual(place.currency, .lira)
        XCTAssertTrue(Calendar.current.isDateInToday(place.date))

        let plain = try store.quickAdd(amount: 7, choiceID: QuickAdd.Choice(categoryID: food.id).id, currency: nil)
        XCTAssertEqual(plain.currency, .lira, "The currency of the last expense")
        XCTAssertEqual(plain.note, "")
        XCTAssertEqual(plain.payment, .cash, "As paid last time")

        XCTAssertFalse(store.hasUnsavedChanges)
        XCTAssertEqual(Set(launch().vault.expenses.map(\.id)).intersection([place.id, plain.id]).count, 2, "On disk")
    }

    @MainActor
    func testBadInputWritesNothing() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        store.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: "", date: .now)
        let before = snapshot()

        XCTAssertThrowsError(try store.quickAdd(amount: 0, choiceID: QuickAdd.Choice(categoryID: food.id).id, currency: nil)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .badAmount)
        }
        XCTAssertThrowsError(try store.quickAdd(amount: 10, choiceID: QuickAdd.Choice(categoryID: UUID()).id, currency: nil)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .unknownChoice, "A category that is not there")
        }
        XCTAssertThrowsError(try store.quickAdd(amount: 10, choiceID: "p|\(food.id.uuidString)|a\nb", currency: nil)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .unknownChoice)
        }
        XCTAssertEqual(store.vault.expenses.count, 1)
        XCTAssertEqual(snapshot(), before)
    }

    @MainActor
    func testNothingIsWrittenWhileThePhoneIsLocked() throws {
        let first = launch()
        let food = try category("Продукты", in: first)
        first.addExpense(amount: 10, currency: .lira, categoryID: food.id, note: "", date: .now)
        let before = snapshot()

        UIApplication.shared.isProtectedDataAvailable = false
        KeyStore.mode = .locked
        let background = AppStore()
        XCTAssertThrowsError(try background.quickAdd(amount: 10, choiceID: QuickAdd.Choice(categoryID: food.id).id, currency: nil)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .notReady)
        }
        XCTAssertEqual(snapshot(), before)
    }

    @MainActor
    func testFailedSaveRecordsNothing() throws {
        let store = launch()
        let food = try category("Продукты", in: store)
        store.addExpense(amount: 10, currency: .usd, categoryID: food.id, note: "", date: .now)
        let before = snapshot()
        let choice = QuickAdd.Choice(categoryID: food.id).id

        KeyStore.mode = .failing(-25300)
        XCTAssertThrowsError(try store.quickAdd(amount: 10, choiceID: choice, currency: .lira)) {
            XCTAssertEqual($0 as? QuickAdd.Failure, .notSaved, "Never «Записано» before it is on disk")
        }
        XCTAssertEqual(store.vault.expenses.count, 1, "Not even in memory: a retry must not double it")
        XCTAssertEqual(store.vault.inputCurrency, .usd)
        XCTAssertFalse(store.hasUnsavedChanges)
        XCTAssertEqual(snapshot(), before)

        KeyStore.mode = .normal
        try store.quickAdd(amount: 10, choiceID: choice, currency: .lira)
        XCTAssertEqual(launch().vault.expenses.count, 2, "The retry is saved once")
    }

    // MARK: Face ID lock

    @MainActor
    func testDataOpenedInTheBackgroundIsLocked() {
        let store = launch()
        XCTAssertFalse(store.isLocked)
        store.lockEnabled = true
        // A quick expense opens the data without any screen; the app must still open locked.
        XCTAssertTrue(launch().isLocked)
    }
}
