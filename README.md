# Duskcode для iOS и iPadOS

Нативный клиент на Swift и SwiftUI: порт [Duskcode для Android](https://github.com/DroBov1Tya/duskcode-android) 0.8.0 с теми же экранами, функциями и палитрой Dusk Dark. Ядро, которое на Android написано на Rust, здесь переписано на Swift. Ответы поступают только от подключённой модели (любой сервер, совместимый с OpenAI Chat Completions, по HTTPS). Ключ хранится в Keychain.

Версия 0.8.0, в разработке. Уже работают:

- чаты с моделью: потоковый ответ (SSE), вызовы инструмента терминала, выбор модели из каталога сервера, уровень рассуждения;
- терминал: встроенная оболочка ios_system и a-Shell через быструю команду, режимы разрешений (спрашивать, выполнять, без вопросов), проверка файлов и вывода;
- проекты с папкой, средой и инструкциями, отчёт об изменённых файлах после хода агента;
- оценка контекста (токенизатор o200k_base), политика контекста чата и сводка для передачи;
- Markdown в ответах, поиск по чату, закреплённые сообщения, ветвление чата, масштаб текста щипком;
- ход агента в фоне с уведомлением о результате;
- интерфейс на английском и русском, ключ провайдера в Keychain.

## Сборка

Нужны Xcode (проверено с Xcode 27.2 и Swift 6.4.2) и [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate        # создаёт DuskCode.xcodeproj и App/Info.plist из project.yml
open DuskCode.xcodeproj  # схема DuskCode, iPhone или iPad, iOS 17+
```

Файл проекта и `App/Info.plist` не хранятся в git: настройки сборки и ключи Info.plist меняются в `project.yml`.

### Нативные фреймворки

Перед первой сборкой приложения соберите фреймворки встроенной оболочки (OpenSSL, libssh2, curl, libarchive и ios_system):

```sh
scripts/build-native.sh          # ~15 минут; повторный запуск без изменений ничего не делает
scripts/build-native.sh --force  # собрать заново
```

Скрипт скачивает исходники по HTTPS, сверяет SHA-256 и подписи PGP авторов и останавливается при любом расхождении. Результат попадает в `Packages/IOSSystem/Frameworks/` (не хранится в git), каждый фреймворк содержит свой `PrivacyInfo.xcprivacy`. Нужны Xcode, CMake и GnuPG (`brew install cmake gnupg`). Рабочая папка задаётся `DUSK_NATIVE_WORK`, по умолчанию `$TMPDIR/duskcode-native`.

OpenSSL входит в список SDK, которым App Store требует подпись. Для сборки на отправку задайте свою подпись: `DUSK_NATIVE_SIGN="Apple Distribution: …" scripts/build-native.sh --force`. Версии, источники и известные уязвимости компонентов перечислены в `Packages/IOSSystem/NATIVE.md`.

Ядро собирается и тестируется без Xcode, на macOS:

```sh
cd Packages/DuskCore
swift build && swift test
```

## Структура

- `project.yml` — описание проекта для XcodeGen: iOS 17, iPhone и iPad, идентификатор `dev.duskcode.ios`, схема URL `duskcode`.
- `Packages/DuskCore` — вся логика без UIKit, по папке на подсистему:
  - `Contract` — типы состояния и запросов (`Snapshot`, `Request`, `Settings`…) и протоколы подсистем;
  - `Engine` — диспетчер и конечный автомат запроса, единственная точка входа для интерфейса;
  - `Store` — чаты, проекты и настройки в SQLite, формат файла тот же, что на Android;
  - `Provider` — Chat Completions поверх URLSession: SSE, вызовы инструмента, `/models`;
  - `Context` — токенизатор o200k_base, оценка контекста и окна моделей;
  - `Markdown`, `Changes`, `TextStats` — разбор ответов, построчный diff, счётчик символов.
- `Packages/IOSSystem` — фреймворки встроенной оболочки: [ios_system](https://github.com/holzschu/ios_system) 3.0.6, OpenSSL, libssh2, curl и libarchive, собираются `scripts/build-native.sh`.
- `App` — приложение: `ChatViewModel`, тема, экраны в `Views`, терминал в `Terminal`, ключ провайдера в `Credentials`, фоновая работа в `Background`, значки, строки (en, ru) и `commandDictionary.plist` в `Resources`.

Интерфейс получает состояние из `Engine.execute(_:)`, а ход ответа — из потока `Engine.updates()`, без опроса.

## Среды терминала

- **iOS** — встроенная оболочка ios_system внутри приложения. Домашняя папка и проекты лежат в `Documents/workspace` и видны в приложении «Файлы».
- **a-Shell** — внешняя среда, аналог Termux на Android. Команды передаются через установленную пользователем быструю команду (Shortcuts), которая выполняет их в [a-Shell](https://holzschu.github.io/a-Shell_iOS/) и возвращает вывод и код завершения. Настройка описана в «Настройки → Терминал и инструменты».

Среда выбирается в настройках и для каждого проекта отдельно. В обеих средах каждая команда запускается в новой оболочке.

## Лицензии

Код — MIT, см. `LICENSE`. Значки — [Phosphor Icons](https://phosphoricons.com), MIT, см. `LICENSE-PHOSPHOR`. ios_system и `commandDictionary.plist` — BSD.
