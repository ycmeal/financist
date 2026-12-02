import SwiftUI

/// Все способы быстро записать трату: «Быстрая трата» из окна сверху экрана (касание по задней панели,
/// кнопка действия, Siri) и способы открыть ввод: виджет, кнопка на экране блокировки.
struct QuickInputView: View {
    var body: some View {
        Form {
            Section {
                StepRow(number: 1, text: "Откройте «Команды» → «+» → Financist → «Быстрая трата» → «Готово».")
                StepRow(number: 2, text: "«Настройки» iPhone → «Универсальный доступ» → «Касание» → «Касание задней панели».")
                StepRow(number: 3, text: "«Двойное касание» → выберите «Быстрая трата».")
            } header: {
                Text("Два касания по крышке")
            } footer: {
                Text("Сверху экрана iPhone спросит «Сколько?», «На что?» и «Картой или наличными?». В «На что?» можно начать набирать: «миг» найдёт Migros, «прод» — «Продукты». Financist не открывается. На заблокированном iPhone сначала Face ID.")
            }

            Section("Виджет под часами") {
                StepRow(number: 1, text: "Подержите палец на экране блокировки.")
                StepRow(number: 2, text: "«Настроить» → «Экран блокировки».")
                StepRow(number: 3, text: "Нажмите на рамку под часами.")
                StepRow(number: 4, text: "Выберите Financist → «Новая трата».")
            }

            Section {
                StepRow(number: 1, text: "На том же экране нажмите «−» у фонарика или камеры.")
                StepRow(number: 2, text: "Нажмите «+» и выберите Financist → «Новая трата».")
            } header: {
                Text("Кнопка вместо фонарика")
            } footer: {
                Text("Нужна iOS 18 или новее.")
            }

            Section("Siri") {
                Text("«Привет, Siri, новая трата в Financist» — откроет ввод.")
                Text("«Привет, Siri, быстрая трата в Financist» — спросит сумму и на что, не открывая приложение.")
            }

            Section {
                StepRow(number: 1, text: "«Настройки» iPhone → «Кнопка действия».")
                StepRow(number: 2, text: "«Быстрая команда» → Financist → «Быстрая трата» (окно сверху) или «Новая трата» (откроет ввод).")
            } header: {
                Text("Кнопка действия")
            } footer: {
                Text("Есть на iPhone 15 Pro и новее.")
            }

            Section {
                Label {
                    Text("Виджет и «Новая трата» только открывают ввод. «Быстрая трата» только записывает: в ответ — то, что вы ввели, без итогов и других трат.")
                } icon: {
                    Image(systemName: "eye.slash.fill").foregroundStyle(.green)
                }
            }
        }
        .warmListBackground()
        .navigationTitle("Быстрый ввод")
        .navigationBarTitleDisplayMode(.inline)
    }
}
