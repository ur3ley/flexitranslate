# Источники данных (каталоги, модели)

Внешние данные, которые приложение использует без сборки/вендоринга кода, и
порядок их обновления.

## Каталог моделей распознавания речи (`assets/stt-models.json`)

| | |
|---|---|
| Источник | Handy, каталог моделей: <https://github.com/cjpais/Handy> (`catalog.json`, schema 2) |
| Лицензия данных | **MIT** |
| Снимок | **2026-11-22** (73 ASR-модели) |
| Что взято | только `role == "asr"`: id, имя, описание (+ `descriptionRu` — ручной перевод 17 моделей в `RU_DESCRIPTIONS` генератора), репозиторий HF, revision, лицензия, семейство, параметры, языки, возможности, квант по умолчанию, файлы (`quant`, `filename`, `size`, `sha256`), плюс из блока `results` — WER FLEURS по языкам (`wer`) и RTF (`speed.gpu`/`speed.cpu`) |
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
python3 scripts/gen-stt-models.py /tmp/opencode/catalog.json assets/stt-models.json
# дата снимка в шапке скрипта — обновить вручную
cmake --build build                     # JSON вшит в бинарь ресурсом
XDG_DATA_HOME=/tmp/opencode/mt ./build/flexitranslate --stt-models-test gigaam-v3-e2e-ctc
```

Обновление — отдельный коммит: смена revision меняет sha256 и размеры, старые
скачанные модели остаются валидными (файл на диске не перепроверяется).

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
