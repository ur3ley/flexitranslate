# Отключение «размышлений» по провайдерам (B-08)

Справочник: какие ключи отправляет FlexiTranslate, чтобы выключить thinking модели,
что подтверждено замером, а где честно не обещаем результат.

Проверено 2026-11-13 на Ollama 0.40.16 и по документации провайдеров. Код:
`aiReasoningFields()` в `src/aimodel.h`; переключатель — «Включить reasoning» в профилях
текста и изображений (`disableReasoning` = инверсия).

## Что уходит в запросе

| Тип провайдера | Ключи при «выключить reasoning» | Состояние | Источник |
|---|---|---|---|
| `ollama` | `think: false` (нативный `/api/chat`) | **работает**, замерено | docs.ollama.com/api/chat |
| `fastflowlm` | `think: false` + `reasoning_effort: "none"` | работает по докам | fastflowlm.com/docs/instructions/server/reasoning_and_tools |
| `gemini` | `reasoning_effort: "none"` | только Gemini 2.5; у 2.5 Pro и 3.x выключить нельзя | ai.google.dev/gemini-api/docs/openai |
| `openai` (OpenAI-совместимый, в т.ч. DeepSeek и др.) | `reasoning_effort: "none"` | где модель поддерживает значение | developers.openai.com/api/reference |
| `lmstudio` | — (ничего не отправляем) | документированного способа нет | lmstudio.ai/docs/developer/openai-compat/chat-completions |
| `custom` | — (ничего не отправляем) | неизвестный сервер, не угадываем | — |

Тип `ollama` работает через **нативный** `/api/chat` (`model`, `messages`, `options.temperature`,
`think`), потому что `think` понимает только он; OpenAI-совместимый слой Ollama этот ключ молча
игнорирует. Если Ollama стоит за прокси, который умеет только `/v1`, — профиль нужно заводить
типом «ИИ · OpenAI-совместимый».

В форме настроек у `lmstudio` и `custom` переключатель «Включить reasoning» неактивен и
объясняет причину в подсказке: обещать неработающее выключение хуже, чем не показывать его.

## Замер (Ollama 0.40.16, `qwen3.8:latest`, 27B Q4)

Один и тот же промпт перевода, `temperature: 0`, `max_tokens: 700`:

| Запрос | Время | Токенов | Ответ |
|---|---|---|---|
| без ключей | 15.2 с | 276 | перевод (thinking съел ~255 токенов) |
| `reasoning_effort: "none"` | 6.0 с | 21 | перевод |
| native `/api/chat`, `think: false` | 5.8 с | 21 | перевод |
| native `/api/chat`, `think: true` | 15.2 с | 276 | перевод |
| compat, `think: false` | 15.3 с | 276 | **ключ проигнорирован** |

Выводы:

1. У Ollama выключает `think: false`, но **только на нативном `/api/chat`**; на OpenAI-совместимом
   слое он игнорируется (276 токенов), поэтому приложение для типа `ollama` ходит на `/api/chat`.
   Равноценная альтернатива на compat-слое — `reasoning_effort: "none"` (её оставили для
   `openai`/`gemini`).
2. `reasoning_content` в ответе может отсутствовать даже при работающем thinking (Ollama
   не всегда его отдаёт) — ориентир по времени и `completion_tokens`, а не по полю.
3. Часть моделей просто не «думает» на коротких простых промптах (`h4rithd/nullguard`,
   `gemma4:e4b`): разницы между режимами нет, и это не значит, что ключ не работает.
4. FastFlowLM применяет `think`/`reasoning_effort` к загруженной модели и **запоминает**
   настройку. Мы отправляем её в каждом запросе — иначе режим «утечёт» в следующий вызов.
   Модели `qwen3-tk`, `lfm2.5-tk`, `deepseek-r1` выключить не умеют в принципе.
5. Сквозная проверка через приложение (`--translate-test` на том же профиле): 6.0 с с
   выключенным reasoning против 24.0 с с включённым — нативный путь живой.

## Как проверить конкретную модель

```bash
curl -s http://127.0.0.1:11434/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "qwen3.8:latest", "stream": false, "temperature": 0, "max_tokens": 700,
  "reasoning_effort": "none",
  "messages": [{"role": "user", "content": "Translate into Russian. Produce only the translation.\n\nHello, world."}]
}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["usage"], (d["choices"][0]["message"].get("content") or "")[:80])'
```

Сравнить с тем же телом без `reasoning_effort`: одинаковые `completion_tokens` и время —
модель либо не думает, либо ключ не поддержан; заметно меньше токенов — выключение работает.

## Что осталось за рамками

- `lmstudio`/`custom` — если появится документированный параметр, добавить в
  `aiReasoningFields()` и включить переключатель (`reasoningSupportedFor()` в
  `SettingsWindow.qml`).
- Gemini 2.5 Pro и 3.x: thinking не отключается; в UI это не различить по типу провайдера —
  знание про модель можно добавить вместе с реестром возможностей моделей (`P-03`).
