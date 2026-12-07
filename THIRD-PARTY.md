# Сторонние компоненты и уведомления

FlexiTranslate распространяется под **GPL-3.0-or-later** (см. [`LICENSE`](LICENSE)).
Ниже перечислены сторонние код и данные, которые входят в состав проекта или
используются при его работе. Все они распространяются под MIT — лицензией,
совместимой с GPL-3.0, — поэтому их включение не меняет лицензию проекта.

Этот файл выполняет роль `NOTICE`: фиксирует источник, версию и уведомления об
авторских правах для того, что распространяется вместе с FlexiTranslate.

## 1. transcribe.cpp — локальный STT-движок

| | |
|---|---|
| Источник | <https://github.com/handy-computer/transcribe.cpp> |
| Версия | v0.4.2, коммит `275cd50d2c4104c204009a197ac091b9687668e5` (2026-11-11) |
| Как используется | git-сабмодуль `third_party/transcribe.cpp`; собирается как библиотека `transcribe` и линкуется в `flexitranslate` (см. `CMakeLists.txt`, опция `FLT_STT_LOCAL`) |
| Лицензия | MIT — `Copyright (c) 2026 The transcribe.cpp authors` |
| Вложенные компоненты | `ggml` — MIT, `Copyright (c) 2023-2026 The ggml authors`; `miniz` — MIT. Полный список и тексты: <https://github.com/handy-computer/transcribe.cpp/blob/v0.4.2/THIRD-PARTY-LICENSES.md> |

Изменения во вложенных компонентах не вносятся; сабмодуль фиксирован на указанном
коммите.

## 2. @handy-computer/models 0.2.3 — алгоритм оценок точности

| | |
|---|---|
| Источник | <https://github.com/handy-computer/models>, пакет `@handy-computer/models` 0.2.3, файл `recommendations.js` |
| Как используется | Порт 1:1 на C++/Qt: `SttModels::gradeForWer()` в [`src/sttmodels.cpp`](src/sttmodels.cpp) — потолки A 5 % / B 10 % / C 20 % / D 30 %, подгрейд шагом ∛2, `F` от 30 % |
| Лицензия | MIT — указана в `package.json` пакета. Апстрим не публикует отдельный файл `LICENSE` и не приводит строку copyright, поэтому правообладатель в явном виде не указан; ниже приведён стандартный текст MIT |

Порт сохраняет поведение оригинала; источник и версия зафиксированы также в
комментарии к функции.

## 3. Каталог моделей Handy — данные

| | |
|---|---|
| Источник | <https://github.com/cjpais/Handy>, `catalog.json` (schema 2) |
| Снимок | 2026-11-22 (73 ASR-модели) |
| Как используется | `assets/stt-models.json` — усечённый снимок (только `role == "asr"`, плюс русские описания); генерируется [`scripts/gen-stt-models.py`](scripts/gen-stt-models.py) и вшивается в бинарь как ресурс `:/data/stt-models.json` |
| Лицензия | MIT — `Copyright (c) 2025 CJ Pais` |
| Что не распространяется | Веса моделей (`*.gguf`) в репозиторий не входят: они скачиваются с Hugging Face и лицензируются отдельно (поле `license` у каждой модели в каталоге) |

## Текст лицензии MIT

Применяется к компонентам 1–3 выше.

```text
MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Среда выполнения (не распространяется с проектом)

- **Qt 6** — динамически линкуется; распространяется по LGPL-3.0 / GPL-3.0 /
  коммерческой лицензии. В репозитории исходники Qt не вендорятся.
- **Внешние CLI** (`ffmpeg`, `handy`, `whisper.cpp`, `tesseract` и т. п.) —
  опциональны, устанавливаются пользователем отдельно и подчиняются своим
  лицензиям. FlexiTranslate вызывает их как отдельные процессы.
