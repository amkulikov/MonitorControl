# MonitorControl — персональная офлайн-сборка

Персональный форк MonitorControl (ветка `personal`) без автообновлений, сетевых обращений и кнопки Donate, со сборкой универсального Release-приложения в GitHub Actions и локальной подписью на целевом Mac.

## Быстрая установка и обновление

```bash
curl -fsSL https://raw.githubusercontent.com/amkulikov/MonitorControl/personal/scripts/install_personal.sh | bash
```

Что делает скрипт:
1. Скачивает последний релиз `MonitorControl.zip` из `amkulikov/MonitorControl`.
2. Распаковывает `MonitorControl.app` и очищает расширенные атрибуты (`xattr -cr`).
3. Использует существующий (или создаёт один раз) самоподписанный сертификат `Personal macOS Local` в `~/Library/Keychains/login.keychain-db` (имя можно переопределить через переменную `LOCAL_CODESIGN_CERT`).
4. Подписывает `MonitorControlHelper.app` (с hardened runtime и его entitlements) и `MonitorControl.app` (с hardened runtime), затем проверяет подпись (`codesign --verify --deep --strict`).
5. Останавливает текущий `MonitorControl`, заменяет `/Applications/MonitorControl.app`, снимает quarantine-атрибуты и запускает приложение.

> При первом запуске скрипта, если сертификат `Personal macOS Local` ещё не создан, macOS может один раз запросить пароль учётной записи или Touch ID для добавления доверия сертификату для подписи кода.

## Что удалено и изменено относительно upstream

- **Удалён Sparkle и автообновления**:
  - удалён `MonitorControl/Support/UpdaterDelegate.swift` и зависимость SPM `Sparkle`;
  - удалены ключи `SUFeedURL`, `SUPublicEDKey`, `SUEnableJavaScript` из `MonitorControl/Info.plist`;
  - удалены `SUEnableAutomaticChecks` и `isBetaChannel` из `PrefKey.swift`;
  - удалены пункты «Check for updates» из меню, настроек (General) и окна «About».
- **Удалена кнопка Donate** из окна «About» (`AboutPrefsViewController.swift` и `Main.storyboard`).
- **Очищена сетевая политика**: в `MonitorControl/InternetAccessPolicy.plist` список `Connections` пуст (`<array/>`).
- **Воспроизводимая сборка без dev-инструментов**:
  - зафиксированы конкретные ревизии SwiftPM-пакетов (`MediaKeyTap`, `Settings`, `SimplyCoreAudio`), удалён `Package.resolved`;
  - убраны dev-скрипты из build phases (`SwiftFormat`, `SwiftLint`, `BartyCrouch`, `Increase Build Number`, `Sync Version Numbers`);
  - папка `.github` исключена из ресурсов `.app`-бандла.
- **Добавлены автоматизация и установщик**:
  - `.github/workflows/build-personal.yml` собирает неподписанный универсальный Release-билд (`arm64` + `x86_64`) и публикует релиз `v<VERSION>-personal`;
  - `scripts/install_personal.sh` скачивает сборку и подписывает её локально на вашем Mac.

## Разрешение «Универсальный доступ» (Accessibility)

Для управления яркостью и громкостью с помощью функциональных/медиа-клавиш macOS требует разрешение **Универсальный доступ**:

- **Системные настройки → Конфиденциальность и безопасность → Универсальный доступ** (*System Settings → Privacy & Security → Accessibility*) → включите **MonitorControl**.

Поскольку каждая установка подписывается одним и тем же стабильным локальным сертификатом `Personal macOS Local`, macOS сохраняет выданное разрешение между последующими обновлениями этой сборки.

Если ранее у вас стоял официальный MonitorControl (подписанный другим сертификатом) и медиа-клавиши перестали работать после перехода на персональную сборку:
- удалите старую строку `MonitorControl` из списка Accessibility (кнопка `−`) и добавьте `/Applications/MonitorControl.app` заново, либо сбросьте разрешение командой:
  ```bash
  tccutil reset Accessibility app.monitorcontrol.MonitorControl
  ```

## Обновление до новой версии upstream

Когда в оригинальном репозитории выйдет новый тег (например, `v4.5.0`):

1. Добавьте upstream-репозиторий (если ещё не добавлен) и получите новые теги:
   ```bash
   git remote add upstream https://github.com/MonitorControl/MonitorControl.git
   git fetch upstream --tags
   ```
2. Перебазируйте ветку `personal` на новый тег upstream:
   ```bash
   git checkout personal
   git rebase v4.5.0
   ```
3. При конфликтах разрешите их и проверьте:
   - в `MonitorControl/` нет ссылок на `Sparkle`, `updaterController`, `UpdaterDelegate`, `automaticUpdateCheck`, `checkForUpdates`, `openDonate`, `SUFeedURL`;
   - в `MonitorControl.xcodeproj/project.pbxproj` обновлены (при необходимости) зафиксированные `revision` для SwiftPM-пакетов, удалены dev build phases и `.github in Resources`;
   - проходят проверки:
     ```bash
     plutil -lint MonitorControl/Info.plist MonitorControl/InternetAccessPolicy.plist MonitorControl.xcodeproj/project.pbxproj
     xmllint --noout MonitorControl/UI/Base.lproj/Main.storyboard
     bash -n scripts/install_personal.sh
     ```
4. Отправьте обновлённую ветку `personal`:
   ```bash
   git push --force-with-lease origin personal
   ```
5. Дождитесь завершения GitHub Actions workflow **Build Personal Offline Release**, после чего обновите приложение на Mac тем же однострочником установки.
