# Как устроен код

Ядро без интерфейса и тонкое приложение над ним. Этот файл говорит, где что лежит и куда
кладётся новое, чтобы у нового файла сразу был дом.

## Верхний уровень

```text
App/                    приложение SwiftUI: экраны, оболочки, Keychain, фон, ресурсы
DuskCodeTests/          тесты, которым нужен процесс приложения (встроенная оболочка)
Packages/
  DuskCore/             ядро: решения и состояние, без UIKit и SwiftUI
    Sources/DuskCore/   по папке на домен
    Sources/DuskShell/  решения встроенной оболочки: командная строка, пути, политика
    Tests/DuskCoreTests/  тесты, по папке на домен ядра
    Tests/DuskShellTests/ тесты DuskShell, по папке на домен
  IOSSystem/            фреймворки встроенной оболочки (ios_system и его зависимости)
scripts/                сборка фреймворков, проверки строк, чистоты и структуры
docs/                   документация для разработчиков
project.yml             описание проекта для XcodeGen
```

Зависимости идут в одну сторону: `App → DuskCore`, `App → DuskShell` и `App → IOSSystem`.
DuskCore не импортирует UIKit, SwiftUI и IOSSystem, только Foundation, SQLite3, `os` и
swift-markdown, поэтому собирается и тестируется на macOS без Xcode. DuskShell — вторая
библиотека того же пакета: только Foundation, без DuskCore. IOSSystem импортирует только
`App/Shell/IOSSystemShell.swift`.

## Правила

1. **Домены, а не слои.** Папка называется по тому, о чём код (`Thread`, `Provider`,
   `Projects`), а не по тому, что он такое (`Models`, `Views`, `Utils`, `Helpers`).
   Папка-свалка означает пропущенный домен.
2. **У модуля одна входная дверь.** Приложение говорит с ядром через `Engine`:
   `execute(_:)` для запросов (`Request`) и `updates()` для хода ответа, а получает типы
   значений (`Snapshot`, `Settings`, `Message`…). Хранилище, провайдер и парсеры
   приложение само не создаёт, их подставляет `Engine.Dependencies`. Внутри ядра у
   домена есть главный тип или протокол (`ChatStore`, `ChatProvider`, `ContextPlanner`,
   `Differ`, `MarkdownParser`), и другие домены зависят от него; реализации встречаются
   только в значениях по умолчанию (`Engine.Dependencies.live`, параметры `init`).
3. **Одна причина для изменения на файл.** Когда у файла появляется вторая причина, он
   делится: тип по областям в `Type+Area.swift` (как `Engine+Turn.swift`) или на
   несколько типов в своих файлах.
4. **Размер файла.** Файл приложения длиннее 400 строк и файл ядра длиннее 800 строк
   считаются дефектом: их делят, а не продлевают.
5. **Около 10 файлов в папке.** Больше 12 файлов Swift в одной папке — дефект: папка
   делится на подпапки по смыслу (как `Context/Tokenizer/`).
6. **Приложение рисует, ядро решает.** В `App/` остаётся показ и работа с системой (окна,
   Keychain, оболочки, уведомления). Всё, что решает, хранит или проверяет, живёт в ядре
   и доходит до экранов через `Snapshot` и `EngineUpdate`.
7. **Переносы — отдельным коммитом.** Коммит, который перемещает файлы, меняет только
   пути: без правок поведения и переименований типов. Он собирается и проходит тесты.

Правила 4 и 5 и направление зависимостей проверяет `scripts/check-clean.sh` (размеры —
через `scripts/structure-map.sh`, импорты — поиском `import UIKit|SwiftUI|IOSSystem`).
Правила 1, 2, 3, 6 и 7 — соглашения, их держит ревью. Решения оболочки (разбор командной
строки, встроенные команды, пути проекта, проверка рабочей папки, политика команд) живут в
`DuskShell` и тестируются на macOS; в `App/Shell/` и `App/Terminal/` остались запуск, текст
на языке пользователя и состояние на экране.

## Карта

Это вывод `scripts/structure-map.sh --doc`: папки и число файлов Swift в самой папке.
`scripts/check-clean.sh` сравнивает его с картой ниже, поэтому новый файл или папка
приходят в одном коммите с правкой карты. Без `--doc` скрипт показывает ещё самый длинный
файл каждой папки.

### App

```text
App/                                       1
  Activity/                                3
  Background/                              1
  Chat/                                    5
  Composer/                                6
  Context/                                 2
  Credentials/                             6
  Localization/                            2
  Markdown/                                7
  Projects/                                1
  Prompts/                                 3
  Providers/                               4
  Settings/                               11
  Shell/                                  10
  Terminal/                                7
    Screen/                                5
  Transcript/                              8
  UI/                                      0
    Theme/                                 3
    Widgets/                               8
  Workspace/                               9
```

- `DuskCodeApp.swift` — точка входа `@main`: создаёт `ChatViewModel` и корневой экран.
- `Activity/` — что агент сделал за ход: строка «Работал N» с шагами и файлами под ответом
  и изменённые файлы шага и всего чата (`Page.changes`). Не здесь: построение diff (ядро, `Changes/`).
- `Background/` — ход агента вне экрана: фоновая задача и уведомление о том, чем он
  кончился. Не здесь: сам ход (ядро, `Engine/`).
- `Chat/` — `ChatViewModel` (состояние, которое читают все экраны, и единственный способ его
  изменить), папки сессий чатов, шторка приватности, приветствие, переименование. Не
  здесь: лента (`Transcript/`), поле ввода (`Composer/`).
- `Composer/` — поле ввода как в оригинале: карточка с полем (`UITextView` с клавишами),
  вставками и очередью сообщений, кольцо контекста, чипы доступа, модели и проекта,
  `/команды` и `@сниппеты`, черновики (`ComposerStore`: на диске с защитой файла, у
  временных чатов только в памяти). Не здесь: правила черновика, команд и очереди (ядро,
  `Composer/`).
- `Context/` — панель контекста: из чего состоит следующий запрос, политика истории чата,
  сводка для передачи. Не здесь: подсчёт токенов и план запроса (ядро, `Context/`).
- `Credentials/` — Keychain: ключи провайдеров, привязанные к адресу (`KeychainSecretStore`,
  `ProviderKeys`), ключ базы, защищённые настройки доступа.
- `Localization/` — выбор языка, таблицы строк (`StringTable`, `uiString`, `uiPlural`) и
  перевод диагностик `dusk.…`. Не здесь: сами строки (`Resources/Strings/`).
- `Markdown/` — отрисовка `[MarkdownBlock]`: текст, заголовки, цитаты, таблицы, карточки
  кода, подсветка, цветные метки, ссылки только http(s) после подтверждения, кэш. Не
  здесь: разбор Markdown и подсветка по токенам (ядро, `Text/`).
- `Projects/` — список проектов и форма проекта.
- `Prompts/` — сохранённые промпты на экране: страница Agent › Chat (системный промпт,
  режимы, сниппеты, файл инструкций проекта), лист промптов композера, файлы в
  Application Support. Не здесь: формат и проверка промптов (ядро, `Prompts/`).
- `Providers/` — профили провайдеров и модели: форма провайдера с проверкой, лист
  «Модель и рассуждение» для чата, ползунок рассуждения, недавние модели. Не здесь:
  запросы к серверу (ядро, `Provider/`), ключи (`Credentials/`).
- `Settings/` — экран настроек по разделам (Agent, Safety, App) с поиском и черновиком,
  который сохраняется одним запросом: модели, инструменты, одобрения и режимы доступа,
  пределы, секреты, внешний вид (выбор темы), язык, доступ a-Shell. Не здесь: запись настроек, умолчания и проверка (ядро,
  `Config/`), ключ (`Credentials/`).
- `Shell/` — где выполняются команды: протокол `Shell`, встроенная оболочка ios_system
  (`IOSSystemShell`, `ProcessBaseline` — состояние процесса, с которого начинается каждый
  запрос), a-Shell через быстрые команды, адаптер `Terminal`, опись файлов проекта до и
  после команды, запуск проверки рабочей папки, имена сред. Не здесь: разбор командной
  строки и встроенные команды (DuskShell, `Script/`), пути проекта и опись папки
  (DuskShell, `Project/`), решение, выполнять ли команду (`Terminal/`), экраны.
- `Terminal/` — ручной терминал (`TerminalPanel`, `Console`), состояние вокруг команд модели,
  которое видит пользователь (`CommandGate`: выбранный режим, пауза, команда на ручной
  проверке), диалоги одобрения и проверки вывода, красная полоса полного доступа.
  `Terminal/Screen/` — сам экран терминала: прокрутка в цветах ANSI и темы, строка
  приглашения, ряд клавиш, панель на iPad и полный экран на iPhone. Не здесь: запуск команд (`Shell/`) и само
  решение по команде (DuskShell, `Permission/`).
- `Transcript/` — лента сообщений: дни с разделителями, пузыри пользователя и ответы во
  всю ширину, действия сообщения, выделение текста, история сообщений с переходом по id,
  масштаб щипком. Не здесь: Markdown (`Markdown/`), шаги хода (`Activity/`).
- `UI/Theme/` — тема, которую носит приложение (`ThemeStore`, цвета `Dusk`), выбор темы и
  шрифты. Не здесь: каталог тем (ядро, `Theme/`). `UI/Widgets/` — общие виджеты, которые не знают
  ни одной фичи: значки, кнопки, поля и строки листов, копирование, длительность.
- `Workspace/` — корневой экран: шапка, меню чата, история чатов с папками и временными
  чатами (выдвижная слева или боковая панель),
  `Page` (перечень листов), `Sheet` (их содержимое), клавиатура.
- `Resources/` — значки и цвета (`Assets.xcassets`), строки по таблицам
  (`Strings/<Area>.xcstrings`, en и ru), `commandDictionary.plist` для ios_system.

### DuskCore

```text
Packages/DuskCore/Sources/DuskCore/        1
  Changes/                                 3
  Composer/                                4
  Config/                                  5
  Context/                                 5
    Tokenizer/                             4
  Engine/                                  6
  Project/                                 1
  Prompts/                                 2
  Provider/                               12
  Request/                                 1
  Secrets/                                 1
  Store/                                   8
  Text/                                    6
    Syntax/                                2
  Theme/                                   2
  Thread/                                  5
  Tools/                                   2
```

- `DuskError.swift` — диагностика с кодом `dusk.…`, общая для всех доменов.
- `Composer/` — правила поля ввода: черновик со вставками и пределами (`Draft`), разбор
  `/команд` (`SlashCommand`), `@`-слово под курсором (`Mention`), очередь сообщений
  (`Outbox`), заполненность контекста (`ContextMeter`). Не здесь: экран (`Composer/` в
  приложении).
- `Changes/` — построчный diff двух описей папки проекта (`Differ`, `LineDiffer`, `Changes`,
  `FileDiff`). Не здесь: опись файлов (DuskShell, `Project/`) и показ (`Activity/`).
- `Config/` — запись настроек `Settings` с умолчаниями и проверкой, политика чата `Policy`
  (провайдер, модель, рассуждение, режим, доступ), настройки хода `TurnSettings`, общие
  пределы `Limits`. Не здесь: экран настроек и ключ провайдера.
- `Context/` — оценка следующего запроса: токенизатор o200k_base (`Tokenizer/`),
  `ContextPlanner`, `Usage`, окна известных моделей. Не здесь: каталог моделей сервера
  (`Provider/`).
- `Engine/` — `Engine`: одна база чатов, одно подключение к провайдеру и не больше одного
  идущего хода; принимает запросы и сообщает подписчикам, как идёт ответ. Не здесь: SQL,
  HTTP, разбор ответов.
- `Project/` — `Project`: папка, к которой привязан чат, и её среда. Не здесь: файлы в
  папке (DuskShell, `Project/`) и SQL (`Store/`).
- `Prompts/` — сохранённые промпты: сниппеты `@name` и режимы чата (`Prompt`,
  `PromptCatalog`) и их файлы (`PromptLibrary`). Не здесь: что из них читает модель
  (`Config/TurnSettings.swift`).
- `Provider/` — профили провайдеров, Chat Completions: `ChatProvider`, `OpenAIProvider`, транспорт, чтение JSON и
  SSE, окно вызовов инструмента, каталог `ModelInfo`. Не здесь: ключ (Keychain в
  приложении) и выполнение команд.
- `Request/` — `Request`: всё, что интерфейс может попросить у `Engine`, и `ToolResult`.
  Не здесь: обработка запросов (`Engine/`).
- `Secrets/` — `SecretStore`: где лежат секреты и привязка секрета к адресу; хранилище в
  памяти для тестов. Не здесь: Keychain (приложение, `Credentials/`).
- `Store/` — `ChatStore` и `SQLiteStore`: чаты, сообщения, проекты, папки и настройки в
  SQLite, схема в формате файла Android; временные чаты только в памяти
  (`EphemeralStore`, `ChatRouter`). Не здесь: решения, что и когда хранить (`Engine/`).
- `Text/` — разбор Markdown ответа в блоки (`MarkdownParser`, `MarkdownBlock`), цветные
  метки `{{tone: label}}` (`Marks`), счёт символов `TextStats`, `String.isBlank`.
  `Text/Syntax/` — подсветка кода по токенам в один проход с пределом входа. Не здесь: отрисовка (приложение, `Markdown/`).
- `Theme/` — каталог тем семейства Dusk (`ThemeCatalog`) с цветами `Theme` и проверкой
  контраста; выбор темы по режиму системы. Не здесь: применение (приложение, `UI/Theme/`).
- `Thread/` — то, что видит интерфейс: `Snapshot`, `TurnProgress`, `EngineUpdate`, `Chat`,
  `Message`; правила JSON всех этих типов — в шапке `Snapshot.swift`. Не здесь: как
  состояние строится (`Engine/`).
- `Tools/` — вызов инструмента моделью: `Command`, которого ждёт ход, и `ActivityStep` с
  `Report` о том, что вышло. Не здесь: описание инструмента для модели (`Provider/`) и
  исполнение (приложение, `Shell/`).

### DuskShell

```text
Packages/DuskCore/Sources/DuskShell/       0
  Permission/                              3
  Project/                                 3
  Script/                                  2
  Terminal/                                6
```

- `Permission/` — решение по каждой команде модели (`CommandPolicy`): выполнить самому,
  оставить пользователю или отправить на ручную проверку, делиться ли выводом, пауза по
  пределу шагов и на повторах; режимы `CommandMode` (от строгого к свободному) и причины
  паузы `CommandPause`. Чистые функции от фактов, которые собирает приложение. Не здесь:
  состояние на экране и хранение режима (приложение, `Terminal/CommandGate.swift`).
- `Project/` — папка проекта: какие относительные пути допустимы (`validPath`), кавычки
  для sh (`quotePath`), вход без перехода по ссылкам для a-Shell (`enterProject`) и для
  встроенной оболочки (`projectFolder`), опись текстовых файлов с пределами и списком
  того, что не читается никогда (`ProjectInventory`), команды проверки «файлы и вывод» и
  что каждая должна напечатать (`WorkspaceCheck`). Не здесь: diff описей (DuskCore,
  `Changes/`), запуск проверки и её текст на языке пользователя (приложение, `Shell/`).
- `Script/` — командная строка встроенной оболочки: список (`;`, перевод строки, `&&`,
  `||`) и слова с кавычками и переменными (`ShellScript`), встроенные команды, которых нет
  в ios_system (`Builtins`: `cd`, `exit`, `test`, `printf`, `umask`…). Не здесь: запуск
  через ios_system (приложение, `Shell/IOSSystemShell.swift`).
- `Terminal/` — модель экрана терминала: прокрутка блоками (`TerminalSession`), вывод с
  ANSI только SGR (`AnsiText`), история команд, рабочая папка между командами,
  дополнение по Tab, куда направить команду (`CommandRoute`). Не здесь: отрисовка
  (приложение, `Terminal/Screen/`).

### DuskCoreTests

```text
Packages/DuskCore/Tests/DuskCoreTests/     1
  Changes/                                 1
  Composer/                                1
  Config/                                  2
  Context/                                 1
  Engine/                                  8
  Prompts/                                 1
  Provider/                                2
  Request/                                 1
  Secrets/                                 1
  Store/                                   6
  Text/                                    4
  Theme/                                   1
  Thread/                                  2
```

- `Composer/` — черновик, `/команды`, `@`-слова, очередь и шкала контекста.
- `Prompts/` — имена, пределы и файлы промптов, упоминания `@name`.
- `Secrets/` — привязка секрета к адресу и хранилище в памяти.
- `Theme/` — каталог тем и контраст текста по WCAG.

### DuskShellTests

```text
Packages/DuskCore/Tests/DuskShellTests/    2
  Permission/                              2
  Project/                                 3
  Script/                                  3
  Terminal/                                2
```

- `Terminal/` — разбор ANSI и прокрутка терминала с пределами.

- `Random.swift` — детерминированный генератор SplitMix64 с постоянными зёрнами для
  тестов свойств и фаззинга.
- `TemporaryFolder.swift` — временная папка для тестов, которым нужны файлы и ссылки.

### IOSSystem

```text
Packages/IOSSystem/Sources/IOSSystem/      1
```

- `IOSSystem.swift` — пустой исходник цели: пакет только отдаёт xcframework из `Frameworks/` (их собирает `scripts/build-native.sh`, состав и версии — в `Packages/IOSSystem/NATIVE.md`).

Тесты лежат в папке того же домена, что и код. Общие помощники: `WireFormat.swift`
(JSON-формат), `Engine/EngineFixture.swift` (движок на памяти и сценарный провайдер),
`Provider/FixtureServer.swift` (локальный HTTP-сервер).

`DuskCodeTests/` — тесты, которым нужен процесс приложения: цель запускается внутри
DuskCode (`xcodebuild test`, схема DuskCode), поэтому ios_system и фреймворки грузятся как
в приложении. Папки повторяют `App/`: `Shell/` проверяет, что один запрос встроенной
оболочки не меняет следующие.

### IOSSystem

`Sources/IOSSystem/IOSSystem.swift` реэкспортирует C API ios_system. Фреймворки собирает
`scripts/build-native.sh` в `Frameworks/` (не хранится в git); состав, источники и
уязвимости — в `Packages/IOSSystem/NATIVE.md`.

## Куда класть новое

- **Настройка.** Поле с умолчанием в `DuskCore/Config/Settings.swift`, его ключ в
  `init(from:)` с `decodeIfPresent` (старые файлы без ключа берут умолчание) и проверка
  там же; тест в `Tests/DuskCoreTests/Config/`. Переключатель — в разделе
  `App/Settings/SettingsPanel.swift`, при росте отдельным файлом в `App/Settings/`.
  Строки — в `Settings.xcstrings`.
- **Лист.** Новый `case` в `App/Workspace/Page.swift` (и в `holdsInput`, если лист держит
  ввод до кнопки сохранения), заголовок, высота и содержимое в `App/Workspace/Sheet.swift`.
  Сам View лежит в папке своей фичи, как `Chat/RenamePage.swift`.
- **Таблица строк.** Файл `App/Resources/Strings/<Area>.xcstrings` с en и ru и `case` в
  `StringTable` (`App/Localization/AppLanguage.swift`). `scripts/check-strings.py` сверяет
  перечень с файлами, ключи с вызовами `uiString`/`uiPlural` и формы множественного числа.
- **Инструмент модели.** Описание и разбор вызова — в `DuskCore/Provider/` (сейчас есть
  только `terminal`, остальное отклоняется как `dusk.unknown_tool`), тип вызова и
  результата — в `DuskCore/Tools/`, ожидание результата в ходе — в `Engine/`. Исполнение —
  в приложении: команды оболочки в `App/Shell/`, состояние одобрения в `App/Terminal/`;
  правила разбора и разрешения — в `DuskShell` (`Script/`, `Permission/`).
- **Провайдер.** Тип, реализующий `ChatProvider`, в `DuskCore/Provider/`; `Engine` получает
  его через `Engine.Dependencies`. Второй провайдер со своим транспортом получает подпапку
  `Provider/<Name>/`, а файлы OpenAI переезжают в `Provider/OpenAI/` отдельным коммитом
  переноса.
- **Новый домен** — папка в `DuskCore/Sources/DuskCore/` и папка тестов с тем же именем,
  а не файл в корне ядра.

## Дальше

- `App/Shell/ShellBridge.swift` даёт `IOSSystemShell.swift` имена `ShellScript`, `Builtins` и
  `BuiltinRedirect` без `import DuskShell`. Когда `IOSSystemShell.swift` импортирует
  DuskShell сам, файл удаляется.
- Флаг `termux: Bool` (Project, Command, Settings, Execution) заменить перечислением сред
  (`ShellEnvironment`), сохранив столбец базы и JSON.
- `CommandGate` проверяется только через `CommandPolicy`; тест самого шлюза ждёт цели
  приложения с тестами (`DuskCodeTests`).
