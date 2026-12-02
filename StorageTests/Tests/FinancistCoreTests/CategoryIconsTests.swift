import XCTest
@testable import FinancistCore

/// The icon picker shows icons by theme: none may get lost or appear twice.
final class CategoryIconsTests: XCTestCase {
    func testGroupsHoldEveryIconOnce() {
        let grouped = CategoryPalette.symbolGroups.flatMap(\.symbols)
        XCTAssertEqual(grouped.count, Set(grouped).count, "No icon twice")
        XCTAssertEqual(Set(grouped), Set(CategoryPalette.symbols), "Every icon has a theme")
    }

    func testDefaultCategoriesUseKnownIcons() {
        let known = Set(CategoryPalette.symbols)
        for category in ExpenseCategory.defaults + ExpenseCategory.incomeDefaults {
            XCTAssertTrue(known.contains(category.symbol), "\(category.name): \(category.symbol)")
        }
    }

    func testEveryColorHasAName() {
        for name in CategoryPalette.names where name != "gray" {
            XCTAssertNotEqual(CategoryPalette.title(named: name), "Серый", name)
        }
    }
}
