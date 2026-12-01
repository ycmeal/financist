import Foundation

/// «Быстрая трата» из системного окна iPhone: двойное касание по задней панели, кнопка действия, Siri.
/// Financist при этом не открывается. Здесь всё, что не зависит от App Intents (их часть —
/// в `App/QuickExpenseIntent.swift`), чтобы правила проверялись тестами.
///
/// Правила безопасности — их нельзя ослаблять:
/// - быстрая трата только записывает. В ответ — только то, что ввели (сумма и на что), без итогов,
///   лимита и баланса. Действий, которые читают траты, нет и не будет: их могла бы вызвать любая
///   установленная команда и отправить траты в интернет;
/// - при включённом входе по Face ID быстрая трата не смотрит в историю трат: в списке «На что?» категории
///   в своём порядке и общеизвестные места (страна — по часовому поясу iPhone), без своих мест и частоты,
///   и название записывается как набрано. Face ID в системном окне не спросить;
/// - сумма и выбор могут прийти от любой команды, поэтому проверяются как чужие данные;
/// - пока iPhone заблокирован или данные не прочитались, ничего не читается и не пишется.
enum QuickAdd {
    /// Почему не записали. В любом из этих случаев ничего не записано — ни на диск, ни в память.
    enum Failure: Error, Equatable {
        /// iPhone заблокирован или данные не прочитались — пусть откроют Financist.
        case notReady
        /// Не сумма: ноль, минус, не число или больше 999 999 999.
        case badAmount
        /// Такой категории нет: удалили или выбор пришёл из чужой команды.
        case unknownChoice
        /// Файл не записался (например, кончилось место). Трата не записана — можно попробовать ещё раз.
        case notSaved
    }

    /// Самая большая сумма — как на клавиатуре ввода: 999 999 999.
    static let maxAmount: Decimal = 999_999_999

    /// Сумма из системного окна приходит дробным числом (0,1 там — 0,1000000000000000055…).
    /// Округляем до копеек валюты. Ноль, минус, бесконечность и слишком большое — не сумма.
    static func amount(_ value: Double, currency: Currency) -> Decimal? {
        guard value.isFinite, value > 0, value < 1_000_000_000 else { return nil }
        // Через строку: Decimal(Double) тащит за собой двоичный хвост.
        guard let exact = Decimal(string: String(format: "%.6f", value), locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        let rounded = exact.rounded(scale: currency.fractionDigits)
        guard rounded > 0, rounded <= maxAmount else { return nil }
        return rounded
    }

    /// Строка списка «На что?»: категория или место с его категорией («Migros · Продукты»).
    struct Choice: Equatable {
        let categoryID: UUID
        /// Место; пусто — просто категория.
        let note: String

        init(categoryID: UUID, note: String = "") {
            self.categoryID = categoryID
            self.note = note
        }

        /// iOS хранит его в настроенной команде, поэтому в нём только категория и название места —
        /// без сумм и дат.
        var id: String {
            note.isEmpty ? "c|\(categoryID.uuidString)" : "p|\(categoryID.uuidString)|\(note)"
        }

        /// Разбор id, пришедшего от iOS или от чужой команды: всё лишнее — не выбор.
        init?(id: String) {
            let parts = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let categoryID = UUID(uuidString: parts[1]) else { return nil }
            switch (parts[0], parts.count) {
            case ("c", 2):
                self.init(categoryID: categoryID)
            case ("p", 3):
                guard let note = QuickAdd.cleanPlace(parts[2]) else { return nil }
                self.init(categoryID: categoryID, note: note)
            default:
                return nil
            }
        }
    }

    /// Самое длинное название места, которое примем из команды.
    static let maxPlaceLength = 60

    /// Невидимые знаки, которые переворачивают текст (U+202E и родня): с ними название читалось бы задом наперёд.
    private static let bidiControls = CharacterSet(charactersIn: "\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}")

    /// Название места из чужих данных: без переводов строк, управляющих символов и знаков, переворачивающих
    /// текст, не длиннее 60 букв. Эмодзи из нескольких частей («👨‍👩‍👧») — можно.
    static func cleanPlace(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxPlaceLength,
              !trimmed.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0)
                      || bidiControls.contains($0)
              })
        else { return nil }
        return trimmed
    }

    /// Сколько строк показывать, когда что-то набрано.
    static let searchLimit = 8
    /// Сколько своих частых мест показывать над категориями, пока ничего не набрано.
    static let ownPlacesOnTop = 3

    /// Что показать в списке «На что?».
    /// - Пока ничего не набрано — несколько своих частых мест («Migros · Продукты»), затем все категории.
    /// - Набирают — подходящие категории («прод», «prod» → «Продукты»), затем места так же, как в «На что?»
    ///   на экране ввода: «миг», «мигрос», «migros» → «Migros · Продукты».
    ///
    /// `categories` — в том порядке, в каком показывать. `places` — подсказки мест; при включённом входе
    /// по Face ID в них нет своей истории (см. `AppStore.quickChoices`).
    static func choices(matching query: String, categories: [ExpenseCategory], places: [Suggestion],
                        near currency: Currency?) -> [Choice] {
        let names = Dictionary(categories.map { ($0.id, SuggestionEngine.key($0.name)) }) { first, _ in first }
        // Только места, которые потом примет `Choice(id:)`, и не «Продукты · Продукты».
        let places = places.filter { place in
            guard let name = names[place.categoryID] else { return false }
            return cleanPlace(place.note) == place.note && SuggestionEngine.key(place.note) != name
        }
        let q = SuggestionEngine.key(query)
        guard !q.isEmpty else {
            let own = places.filter { $0.count > 0 }.prefix(ownPlacesOnTop)
            return own.map { Choice(categoryID: $0.categoryID, note: $0.note) }
                + categories.map { Choice(categoryID: $0.id) }
        }

        var result = categories
            .filter { category in
                let key = SuggestionEngine.key(category.name)
                return key.hasPrefix(q) || key.split(separator: " ").contains { $0.hasPrefix(q) }
            }
            .map { Choice(categoryID: $0.id) }

        // Набрали название целиком («мигрос») — это место первым; дальше похожие.
        var found: [Suggestion] = []
        if let exact = SuggestionEngine.exact(query, in: places) { found.append(exact) }
        for place in SuggestionEngine.match(query, in: places, near: currency, limit: searchLimit)
        where !found.contains(place) {
            found.append(place)
        }
        for place in found {
            let choice = Choice(categoryID: place.categoryID, note: place.note)
            if !result.contains(choice) { result.append(choice) }
        }
        return Array(result.prefix(searchLimit))
    }
}
