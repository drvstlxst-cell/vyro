# Сборка неподписанного IPA

1. Создайте на github.com НОВЫЙ ПУБЛИЧНЫЙ репозиторий (публичный: бесплатные минуты macOS и требование GPL).
2. Загрузите в него содержимое этой папки (включая скрытую `.github`).
3. Settings → Secrets and variables → Actions → New secret: `TG_API_ID` и `TG_API_HASH` (с my.telegram.org/apps).
4. Actions → Build unsigned Telegram iOS IPA → Run workflow.
5. По окончании скачайте артефакт `Telegram-unsigned-ipa`, подпишите Sideloadly/AltStore.

Если сборка упала, пришлите последние ~100 строк лога шага Build IPA.
