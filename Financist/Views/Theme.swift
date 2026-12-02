import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let financistBackup = UTType(exportedAs: "com.ycmeal.financist.backup")
}

extension View {
    /// Фон палитры вместо серого для списков и форм.
    func warmListBackground() -> some View {
        modifier(PaletteListBackground())
    }
}

private struct PaletteListBackground: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
    }
}

/// Значок категории в цветном скруглённом квадрате, как в «Настройках» iOS.
/// Растёт вместе с размером шрифта.
struct CategoryIcon: View {
    let category: ExpenseCategory
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 34

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(category.color, in: .rect(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

/// При очень крупном шрифте ставит элементы друг под другом, иначе — в строку.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

/// Шестерёнка слева вверху вкладок: настройки открываются шторкой поверх.
struct SettingsButton: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Button { store.showingSettings = true } label: {
            Image(systemName: "gearshape")
        }
        .accessibilityLabel("Настройки")
    }
}

/// Размер текста в приложении. Их два, и оба закреплены: настройка шрифта в iPhone дальше на раскладку
/// не влияет — плитки не встают друг под друга, строки не складываются.
/// Хранится в настройках приложения (не в тратах).
enum TextSize: String, CaseIterable, Identifiable {
    /// Крупный, если в iPhone выбран шрифт крупнее обычного, иначе обычный.
    case auto
    case normal
    /// Примерно на 20% крупнее обычного.
    case large

    static let storageKey = "textSize"

    var id: Self { self }

    var title: String {
        switch self {
        case .auto: "Как в iPhone"
        case .normal: "Обычный"
        case .large: "Крупный"
        }
    }

    /// Размер для всего приложения: обычный — стандартный размер iOS, крупный — на две ступени больше.
    func resolved(system: DynamicTypeSize) -> DynamicTypeSize {
        switch self {
        case .auto: system > .large ? .xxLarge : .large
        case .normal: .large
        case .large: .xxLarge
        }
    }
}

extension View {
    /// Закреплённый размер текста (см. `TextSize`). Стоит на корне приложения и ещё раз на больших шторках:
    /// если шторка не унаследует размер, всё равно будет тот же. Повторное применение ничего не меняет.
    func appTextSize() -> some View {
        modifier(AppTextSize())
    }

    /// «Траты пока не сохранились» — показывается там, где сейчас верхний экран (`when`).
    func saveProblemAlert(when visible: Bool) -> some View {
        modifier(SaveProblemAlert(visible: visible))
    }
}

private struct AppTextSize: ViewModifier {
    /// Шрифт, выбранный в iPhone (или уже закреплённый выше).
    @Environment(\.dynamicTypeSize) private var current
    @AppStorage(TextSize.storageKey) private var textSize: TextSize = .auto

    func body(content: Content) -> some View {
        content.dynamicTypeSize(textSize.resolved(system: current))
    }
}

private struct SaveProblemAlert: ViewModifier {
    @Environment(AppStore.self) private var store
    let visible: Bool

    func body(content: Content) -> some View {
        content.alert("Траты пока не сохранились",
                      isPresented: Binding(get: { visible && store.saveProblem != nil },
                                           set: { if !$0 { store.saveProblem = nil } })) {
            Button("Попробовать ещё раз") { store.retryUnsavedChanges() }
            Button("Позже", role: .cancel) {}
        } message: {
            switch store.saveProblem {
            case .outOfSpace:
                Text("На iPhone закончилось место. Освободите немного места (например, удалите старые видео) — Financist сохранит всё сам. Не закрывайте приложение до этого.")
            case .other(let detail):
                Text("Не закрывайте приложение — Financist попробует ещё раз.\n\n\(detail)")
            case nil:
                Text("")
            }
        }
    }
}

struct DisplayCurrencyMenu: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Menu {
            Picker("Показывать в валюте", selection: $store.displayCurrency) {
                ForEach(Currency.allCases) { Text("\($0.flag) \($0.code)").tag($0) }
            }
        } label: {
            Text(store.displayCurrency.code)
                .font(.subheadline.weight(.semibold))
        }
        .accessibilityLabel("Валюта итогов: \(store.displayCurrency.code)")
    }
}

extension View {
    /// Откуда «вырастает» экран (iOS 18): кнопка или строка. На iOS 17 — обычное появление.
    @ViewBuilder
    func zoomSource(_ id: some Hashable, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.0)
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Экран, который «вырастает» из `zoomSource` с тем же id и сворачивается обратно.
    @ViewBuilder
    func zoomDestination(_ id: some Hashable, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.0)
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }
}
