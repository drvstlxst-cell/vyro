# Telegram iOS fork — дополнительные функции

Форк официального [TelegramMessenger/Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS).
Собирается поверх апстрима: скрипт клонирует официальный репозиторий, накладывает патч
`patches/extra-features.patch`, билдит неподписанный IPA на macOS-раннере GitHub Actions.

База — тег `release-13.2`: в `release-13.5` уже используются API iOS 27.1
(`UIView.reservedRegions`), которых нет в публичных Xcode-раннерах. Патч заодно убирает
эти вызовы из `submodules/Display`, иначе компиляция на Xcode 26.x невозможна.

Ничего не переписано с нуля: авторизация, MTProto, чаты, звонки, медиа — оригинальные.

## Что добавляет патч

Новый раздел **Настройки → Дополнительные функции** (встроен в существующий экран настроек).

| Функция | Где работает | Как реализовано |
|---|---|---|
| Главный выключатель | все функции разом | `ExtraFeaturesSettings.masterEnabled`, при выключении остальные значения читаются как «по умолчанию» |
| Скрыть ряд историй | список чатов | `shouldDisplayStoriesInChatListHeader` в `ChatListUI` |
| Свои углы пузырей | чаты | `PresentationData.withUpdate(chatBubbleCorners:)` + подмена в пайплайне `updatedPresentationData` |
| Радиус углов (6–24 pt) | чаты | тот же пайплайн, значение едет в `PresentationChatBubbleCorners` |
| Секунды во времени сообщения | сообщения | `stringForMessageTimestamp(..., withSeconds:)` из `TextFormat` |
| Метка DEMO | экран настроек | локальный флаг, никаких серверных изменений |

Все настройки локальные: `ApplicationSpecificSharedDataKeys.extraFeaturesSettings`,
ключ 26 в `PostboxKeys`. На серверы Telegram не уходит ничего.

## Сборка IPA

1. Создать **публичный** репозиторий и залить содержимое этой папки (включая `.github`).
2. `Settings → Secrets and variables → Actions`:
   - `TG_API_ID` — из [my.telegram.org/apps](https://my.telegram.org/apps)
   - `TG_API_HASH` — оттуда же
3. Actions → **Build Telegram iOS fork (unsigned IPA)** → Run workflow.
4. Забрать артефакт `Telegram-fork-unsigned-ipa`, подписать Sideloadly / AltStore.

Прогон занимает 40–90 минут: первый сбор тянет Bazel-зависимости, дальше работает кэш.

## Правка патча

Патч лежит как обычный `git diff` к апстриму. Рабочий цикл:

```sh
git clone --recurse-submodules https://github.com/TelegramMessenger/Telegram-iOS.git tg
cd tg
git apply ../patches/extra-features.patch
# ...правки...
git diff > ../patches/extra-features.patch
```

Проверка перед пушем:

```sh
git apply --check ../patches/extra-features.patch
```

## Лицензия

Код апстрима — GPL-2.0 (см. `LICENSE` в Telegram-iOS и `third-party` подмодули).
Патч распространяется на тех же условиях.
