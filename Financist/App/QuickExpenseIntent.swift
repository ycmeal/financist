import AppIntents
import Foundation

/// «Быстрая трата»: сумма, «на что» и «картой или наличными» — в системном окне сверху экрана,
/// Financist не открывается.
/// Запускается двойным касанием по задней панели (через команду), кнопкой действия или Siri.
///
/// Живёт только в приложении, не в виджете: трата пишется через тот же `AppStore.shared`, что и экраны.
/// Отдельный процесс со своей копией данных затёр бы траты при сохранении.
/// Правила безопасности — в `Models/QuickAdd.swift`.
struct QuickExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Быстрая трата"
    static var description = IntentDescription("Сумма, на что и чем платили — в окне сверху экрана. Financist не открывается.")
    static var openAppWhenRun = false
    /// На заблокированном iPhone сначала Face ID или код-пароль именно этого iPhone — даже если просят
    /// с часов или HomePod. Да и данные, пока iPhone заблокирован, не прочитать.
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Сумма", requestValueDialog: "Сколько?")
    var amount: Double

    @Parameter(title: "На что", requestValueDialog: "На что?")
    var choice: QuickChoiceEntity

    @Parameter(title: "Чем платили", requestValueDialog: "Картой или наличными?")
    var payment: QuickPayment

    /// Пусто — валюта прошлой траты, как на экране ввода.
    @Parameter(title: "Валюта")
    var currency: QuickCurrency?

    static var parameterSummary: some ParameterSummary {
        Summary("Записать \(\.$amount) на \(\.$choice), \(\.$payment)") {
            \.$currency
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // iOS запоминает каждый запуск вместе с суммой для подсказок Siri — стираем прошлые.
        await Self.forgetDonations()
        let store = AppStore.shared
        let expense = try store.quickAdd(amount: amount, choiceID: choice.id, currency: currency?.currency,
                                         payment: payment.method)
        let category = store.category(for: expense.categoryID).name
        let what = expense.note.isEmpty ? category : "\(expense.note) · \(category)"
        // В ответе только то, что ввели: никаких итогов, лимита и баланса.
        return .result(dialog: "Записано: \(expense.currency.format(expense.amount)) · \(what) · \(payment.method.phrase)")
    }

    /// Просит iOS стереть из подсказок Siri запомненные запуски быстрой траты (в них суммы и места).
    /// Последний запуск iOS запоминает уже после ответа — его сотрёт следующий запуск или открытие Financist.
    /// Стирает ли iOS так и то, что запомнила сама, Apple не пишет: надёжно — выключить обучение Siri
    /// на Financist в настройках iPhone.
    static func forgetDonations() async {
        _ = try? await IntentDonationManager.shared.deleteDonations(
            matching: .intentType(QuickExpenseIntent.self, entityIdentifier: nil))
    }
}

extension QuickAdd.Failure: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Траты сейчас не открыть. Разблокируйте iPhone или откройте Financist."
        case .badAmount: "Такую сумму не записать: нужна больше нуля и не больше 999 999 999."
        case .unknownChoice: "Такой категории уже нет. Выберите другую."
        case .notSaved: "Трата не записалась: iPhone не дал сохранить файл. Попробуйте ещё раз или откройте Financist."
        }
    }
}

// MARK: - «На что?»

/// Строка списка «На что?»: категория («Продукты») или знакомое место с категорией («Migros», под ним «Продукты»).
struct QuickChoiceEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "На что"
    static var defaultQuery = QuickChoiceQuery()

    let id: String
    let title: String
    let subtitle: String?
    let symbol: String

    var displayRepresentation: DisplayRepresentation {
        if let subtitle {
            return DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)",
                                         image: DisplayRepresentation.Image(systemName: symbol))
        }
        return DisplayRepresentation(title: "\(title)", image: DisplayRepresentation.Image(systemName: symbol))
    }

    /// nil — такой категории нет.
    @MainActor
    init?(_ choice: QuickAdd.Choice, store: AppStore) {
        guard let category = store.vault.categories.first(where: { $0.id == choice.categoryID }) else { return nil }
        id = choice.id
        symbol = category.symbol
        if choice.note.isEmpty {
            title = category.name
            subtitle = nil
        } else {
            title = choice.note
            subtitle = category.name
        }
    }
}

/// Список и поиск для «На что?». iOS спрашивает его в системном окне: сначала `suggestedEntities`,
/// а когда набирают текст — `entities(matching:)`.
struct QuickChoiceQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [QuickChoiceEntity] {
        let store = AppStore.shared
        guard store.readyForQuickAdd() else { return [] }
        return identifiers.compactMap { id in
            QuickAdd.Choice(id: id).flatMap { QuickChoiceEntity($0, store: store) }
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [QuickChoiceEntity] {
        let store = AppStore.shared
        return store.quickChoices(matching: string).compactMap { QuickChoiceEntity($0, store: store) }
    }

    @MainActor
    func suggestedEntities() async throws -> [QuickChoiceEntity] {
        let store = AppStore.shared
        return store.quickChoices(matching: "").compactMap { QuickChoiceEntity($0, store: store) }
    }
}

// MARK: - Чем платили

/// «Картой или наличными?» — третий вопрос после «На что?». В настройках команды можно закрепить ответ.
enum QuickPayment: String, AppEnum {
    case card
    case cash

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Чем платили"
    static var caseDisplayRepresentations: [QuickPayment: DisplayRepresentation] = [
        .card: DisplayRepresentation(title: "Картой", image: DisplayRepresentation.Image(systemName: "creditcard")),
        .cash: DisplayRepresentation(title: "Наличными", image: DisplayRepresentation.Image(systemName: "banknote")),
    ]

    var method: PaymentMethod {
        switch self {
        case .card: .card
        case .cash: .cash
        }
    }
}

// MARK: - Валюта

/// Валюта быстрой траты. Можно задать в настройках команды; по умолчанию — валюта прошлой траты.
enum QuickCurrency: String, AppEnum {
    case lira = "TRY"
    case usd = "USD"
    case eur = "EUR"
    case rub = "RUB"
    case uzs = "UZS"
    case aed = "AED"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Валюта"
    static var caseDisplayRepresentations: [QuickCurrency: DisplayRepresentation] = [
        .lira: DisplayRepresentation(title: "Турецкая лира", subtitle: "₺"),
        .usd: DisplayRepresentation(title: "Доллар США", subtitle: "$"),
        .eur: DisplayRepresentation(title: "Евро", subtitle: "€"),
        .rub: DisplayRepresentation(title: "Российский рубль", subtitle: "₽"),
        .uzs: DisplayRepresentation(title: "Узбекский сум", subtitle: "сум"),
        .aed: DisplayRepresentation(title: "Дирхам ОАЭ", subtitle: "AED"),
    ]

    var currency: Currency {
        switch self {
        case .lira: .lira
        case .usd: .usd
        case .eur: .eur
        case .rub: .rub
        case .uzs: .uzs
        case .aed: .aed
        }
    }
}
