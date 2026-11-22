# Источники данных (каталоги, модели)

Внешние данные, которые приложение использует без сборки/вендоринга кода, и
порядок их обновления.

## Каталог моделей распознавания речи (`assets/stt-models.json`)

| | |
|---|---|
| Источник | Handy, каталог моделей: <https://github.com/cjpais/Handy> (`catalog.json`, schema 2) |
| Лицензия данных | **MIT** |
| Снимок | **2026-11-22** (73 ASR-модели) |
| Что взято | только `role == "asr"`: id, имя, описание (+ `descriptionRu` — см. «Перевод описаний» ниже), репозиторий HF, revision, лицензия, семейство, параметры, языки, возможности, квант по умолчанию, файлы (`quant`, `filename`, `size`, `sha256`), плюс из блока `results` — WER FLEURS по языкам (`wer`) и RTF (`speed.gpu`/`speed.cpu`) |
| Чего нет | methodology, benchmarks, язык-детектор, не-ASR роли (TTS, VAD), доверительные интервалы WER |
| Файл в проекте | `assets/stt-models.json` (~110 КБ), ресурс `:/data/stt-models.json` |
| Генератор | `scripts/gen-stt-models.py` (шапка файла — источник и дата) |
| Читает код | `src/sttmodels.cpp` (`SttModels::loadCatalog`), диалог `qml/SttModelsDialog.qml` |

Веса моделей (`*.gguf`) не вендорятся: они скачиваются с Hugging Face по
адресу `https://huggingface.co/<repository>/resolve/<revision>/<filename>` в
`<GenericDataLocation>/flexitranslate/models` (обычно
`~/.local/share/flexitranslate/models`, права 0700) и проверяются по SHA-256
из каталога — репозиторий и revision из каталога фиксируют конкретную ревизию
файла.

### Как обновить

```bash
curl -L https://raw.githubusercontent.com/cjpais/Handy/main/catalog.json -o /tmp/opencode/catalog.json
python3 scripts/gen-stt-models.py --translate /tmp/opencode/catalog.json assets/stt-models.json
# дата снимка в шапке скрипта — обновить вручную
cmake --build build                     # JSON вшит в бинарь ресурсом
XDG_DATA_HOME=/tmp/opencode/mt ./build/flexitranslate --stt-models-test gigaam-v3-e2e-ctc
```

Обновление — отдельный коммит: смена revision меняет sha256 и размеры, старые
скачанные модели остаются валидными (файл на диске не перепроверяется).

### Перевод описаний на русский

`descriptionRu` заполняется в два слоя, приоритет сверху вниз:

1. **Ручные оверрайды** — словарь `RU_DESCRIPTIONS` в `scripts/gen-stt-models.py`
   (17 моделей, интересных русскоязычному пользователю: все с русским языком и
   рекомендованные). Машинный перевод их **никогда не перезаписывает**;
   правится руками, при опечатке в id генератор падает.
2. **Машинный перевод** английского `description` — для всех остальных моделей,
   у которых описание в каталоге есть.

Пустое `descriptionRu` остаётся у моделей без описания в каталоге (~41 шт.) и при
неудачном переводе; QML тогда показывает английский `description`, а генератор
печатает в конце список таких id.

Движки (`--engine`), по умолчанию `libretranslate`:

| Движок | Запрос | Примечание |
|---|---|---|
| `libretranslate` | `POST {url}/translate` `{q, source:"en", target:"ru", format:"text"}` | локальный инстанс: `--url http://127.0.0.1:5000` (по умолчанию) |
| `lingva` | `GET {url}/api/v1/en/ru/<urlencoded>` | публичный инстанс: `--url https://lingva.ml` |
| `ollama` | `POST {url}/api/generate` (`model`, `prompt`, `stream:false`) | требует `--model`; промпт просит «одной строкой, без пояснений», в контексте — что это описания ASR-моделей (иначе речь путается с переводом) |

Санити-проверки: пауза `--delay` (по умолчанию 0,25 с — около 4 запросов/с),
повтор при 429/5xx и сетевых ошибках (3 попытки с нарастающей паузой), таймаут
`--timeout` 20 с. Результат отбраковывается, если пуст, совпадает с английским,
не содержит кириллицы или начинается с «Переведи»; trailing-точка срезается,
чтобы стиль совпадал с ручными оверрайдами.

Кэш — `scripts/.translate-cache.json` (`{ "<sha1 нормализованного английского>":
"<перевод>" }`, в `.gitignore`): при повторном запуске переводятся только строки,
которых в кэше нет, остальные берутся из кэша. Поэтому обновление каталога
переводит лишь новые/изменённые описания; записи, больше не встречающиеся в
каталоге, удаляются. Ключ — хэш текста, а не движок: после смены движка (или
промпта) без `--refresh` будут по-прежнему отдаваться старые переводы из кэша.

```bash
# локальный LibreTranslate (быстрый, но термины ASR переводит хуже)
python3 scripts/gen-stt-models.py --translate

# локальная LLM — качественнее на терминах (медленнее: ~2 мин на 15 строк)
python3 scripts/gen-stt-models.py --translate --engine ollama --model translategemma:27b-it-q8_0
# смена движка/промпта — перевести заново, игнорируя кэш
python3 scripts/gen-stt-models.py --translate --engine ollama --model ... --refresh

# без --translate сеть не трогается: descriptionRu собирается только из кэша
python3 scripts/gen-stt-models.py /tmp/opencode/catalog.json assets/stt-models.json
```

В конце генератор печатает сводку: «ручные оверрайды: N, из кэша: M,
переведено: K, ошибок: E, нет кэша: U, без английского описания: S» и, при
`--translate`, число запросов к движку и путь кэша.

### Грейды A…C — наши, не Handy

Handy не присваивает грейдов; шкала в `src/sttmodels.cpp`
(`accuracyGrade`/`speedGrade`) и в футере диалога:

| Точность (WER RU, FLEURS) | Грейд | Скорость (×RTF, GPU) | Грейд |
|---|---|---|---|
| < 5,0 % | A | ≥ 25 | A |
| 5,0–5,9 | A− | 15–24,9 | A− |
| 6,0–7,4 | B+ | 8–14,9 | B+ |
| 7,5–9,9 | B | 3–7,9 | B |
| 10–14,9 | B− | 1,5–2,9 | C+ |
| 15–24,9 | C+ | < 1,5 | C |
| ≥ 25 | C | | |

Нет данных WER для `ru` — грейд «—» (и модель не попадает в фильтр «Для
русского»). Русский определяется по коду `ru` и региональным вариантам (`ru-RU`,
`ru_RU`, например у Nemotron): у модели без него в строке диалога стоит серый
бейдж «без RU».

## Языки Tesseract (`assets/tessdata-languages.json`)

Справочник кодов/названий языков для `tessdata_best` (Apache-2.0), читает
`src/tessdata.cpp`. Сами данные `*.traineddata` скачиваются с GitHub
(`tesseract-ocr/tessdata_best`) в
`<GenericDataLocation>/flexitranslate/tessdata`.
