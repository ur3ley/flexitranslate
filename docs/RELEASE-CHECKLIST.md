# Публикация, лицензии и чек-лист перед релизом

Практическая памятка: что проверить перед публикацией/крупным релизом, как
откатывать историю и что обновлять при смене сторонних зависимостей.

## Текущий статус публикации

| | |
|---|---|
| Публичный репозиторий | <https://github.com/ur3ley/flexitranslate> (открыт 2026-12-07) |
| Ветка | `main` |
| История | переписана 2026-12-07 (см. «Перезапись истории»): SHA изменились |
| Старый приватный репо | `ur3ley/flexitranslate01` (история до перезаписи, в ней старый скриншот рабочего стола) — **удалить после проверки** |
| Бэкап до перезаписи | `/data/backups/flexitranslate-2026-12-07.bundle`, `/data/backups/flexitranslate-git-2026-12-07/` |

Что было вычищено из истории 2026-12-07:

- `design/screenshots/settings-theme-popup.png` — скриншот всего рабочего стола
  (имя пользователя, домашние пути, личные приложения);
- корневой dev-ярлык `flexitranslate.desktop` с абсолютным `/home/...`;
- все `/home/<user>` → `@HOME@` в шаблоне `deploy/flexitranslate.desktop`
  и `sed` в `deploy/deploy.sh` (в `HISTORY.md`/`JOURNAL.md` — `~/`);
- email автора/коммиттера → `160170066+ur3ley@users.noreply.github.com`.

## Чек-лист перед публикацией / релизом

1. **Сборка и тесты**: `cmake --build build && ctest --test-dir build`.
2. **Рабочее дерево**: `git status` чистый (или осознанные изменения); `git log --oneline -5`.
3. **Секреты в HEAD и истории**:
   ```bash
   git grep -nEI 'sk-[A-Za-z0-9_-]{16,}|ghp_|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY-----|Bearer [A-Za-z0-9._-]{20,}'
   git rev-list --all | xargs -r -n50 git grep -lE '<те же паттерны>'
   ```
   Ключи провайдеров должны быть только в KWallet (`provider/<id>`), в БД — лишь
   флаг `hasApiKey`; `apiKey` в профилях пустой.
4. **Персональные данные**:
   - скриншоты — только окно приложения, без панели задач, трея, терминала,
     имён пользователей и домашних каталогов;
   - никаких `Exec=/home/<user>/...` в `.desktop`; в шаблоне `deploy/` — `@HOME@`;
   - `grep -rn '/home/' --include='*.md' --include='*.desktop' --include='*.sh' .`;
   - `design/mockup.html` — только плейсхолдеры вида `/home/user`.
5. **`.gitignore`** покрывает: `.env`, `.env.*` (кроме `.env.example`), `*.key`,
   `*.pem`, `*.p12`, `*.pfx`, `id_rsa*`, `credentials*`, `*.db`, `*.sqlite*`,
   `*.local`, `*.log`, `*.bak`, `build/`, `dist/`, `tasks/`, `.opencode/`.
6. **Лицензии**:
   - `LICENSE` (GPL-3.0-or-later) на месте;
   - `THIRD-PARTY.md` актуален (см. ниже);
   - в README есть раздел «Благодарности» со ссылками на апстримы.
7. **Никаких секретов в `.git/config`**: remote без логина/токена в URL.
8. **Решение о видимости** принимает владелец: `gh repo edit --visibility public`
   (после проверки). Публикация — отдельное действие, не часть обычного push.

## Перезапись истории (если личное/секрет попали в коммиты)

Сначала **ротировать** ключ, если это настоящий секрет: история — не единственное
место утечки.

```bash
# 1. Бэкап
git bundle create /data/backups/flexitranslate-$(date +%F).bundle --all
cp -a .git /data/backups/flexitranslate-git-$(date +%F)

# 2. Убрать файл из всей истории
git filter-repo --force --invert-paths --path ПУТЬ/К/ФАЙЛУ

# 3. Заменить текст (literal: — без regex)
printf 'literal:/home/user==>@HOME@\n' > /tmp/opencode/replace.txt
git filter-repo --force --replace-text /tmp/opencode/replace.txt

# 4. Сменить email автора (mailmap)
printf 'Имя <ID+user@users.noreply.github.com> <old@example.com>\n' > /tmp/opencode/mailmap.txt
git filter-repo --force --mailmap /tmp/opencode/mailmap.txt

# 5. Убрать мусор и вернуть remote (filter-repo его удаляет)
git reflog expire --expire=now --all && git gc --prune=now
git remote add origin https://github.com/USER/REPO.git

# 6. Переписать удалённую ветку
git push --force-with-lease -u origin main
```

Помнить:

- SHA всех коммитов меняются; другие клоны нужно переклонировать;
- после force-push GitHub какое-то время может отдавать старые коммиты по прямому
  SHA; для гарантированной зачистки — удалить и пересоздать репозиторий (или
  запросить purge в поддержке);
- перед `filter-repo` рабочее дерево должно быть чистым: незакоммиченное — в stash
  (`git stash push -m pre-rewrite -- файл`), после — `git stash pop`;
- локальные `.git/modules/*` (сабмодуль) не входят в push-пакет.

## Сторонние компоненты: что обновлять

Канонический источник уведомлений — `THIRD-PARTY.md`. При обновлении зависимостей
обновлять там версию/коммит/дату и проверять полноту copyright-строк.

| Компонент | Где в проекте | Что обновить при апгрейде |
|---|---|---|
| `handy-computer/transcribe.cpp` (MIT) | сабмодуль `third_party/transcribe.cpp`, CMake `FLT_STT_LOCAL` | версия/коммит в `THIRD-PARTY.md` и в комментарии `CMakeLists.txt`; проверить их `THIRD-PARTY-LICENSES.md` (ggml/miniz); сборка + `ctest` |
| `@handy-computer/models` 0.2.3 (MIT) | порт `recommendations.js` → `SttModels::gradeForWer()` (`src/sttmodels.cpp`) | при изменении алгоритма — версия пакета в `THIRD-PARTY.md` и комментарии функции; прогнать проверки грейдов |
| `cjpais/Handy` `catalog.json` (MIT) | `assets/stt-models.json`, генератор `scripts/gen-stt-models.py` | `docs/DATA-SOURCES.md` (дата снимка), `assets/stt-models.json`, дата в шапке генератора, `THIRD-PARTY.md` |
| Новая зависимость | — | совместимость с GPL-3.0 (MIT/BSD/Apache-2.0 — да; проприетарные — нет), запись в `THIRD-PARTY.md` + ссылка в «Благодарностях» README |

Правило проекта: чужой код/данные — только с явной фиксацией источника и
совместимой лицензии. Модели (`*.gguf`) не вендорятся и лицензируются отдельно
(поле `license` в каталоге).

## Репозиторий и коммиты

- Коммит — только по явной команде владельца; формат `YYYY-MM-DD — краткое описание`.
- Один завершённый этап = один коммит (чтобы откат был точечным).
- Не коммитить: личные скриншоты, `.desktop` с абсолютными путями, `build/`,
  `dist/`, `tasks/`, `.opencode/`, `scripts/.translate-cache.json`.
- Секреты — в KWallet; токены/ключи в репозиторий не попадают никогда.
