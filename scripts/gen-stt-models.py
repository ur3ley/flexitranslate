#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate assets/stt-models.json from the Handy model catalog.

Source:  https://github.com/cjpais/Handy — catalog.json (schema 2),
         MIT license, snapshot 2026-11-22.
Input:   catalog.json (download or copy the upstream file, e.g. to /tmp/opencode/catalog.json).
Output:  assets/stt-models.json — trimmed to ASR models, embedded into the
         binary as :/data/stt-models.json (qt_add_resources) and read by
         src/sttmodels.cpp.

What is kept per model (role == "asr" only):
  id, name, description, descriptionRu, repository, revision, license, family,
  parameters, languages, capabilities, quant, curated,
  files: [{ quant, filename, size, sha256 }],
  wer:   { <lang>: <error percent from results[id].accuracy> },
  speed: { gpu: <RTF from results[id].performance.accelerated>, cpu: <...cpu> }

descriptionRu — русское описание для UI:
  * RU_DESCRIPTIONS ниже — ручные оверрайды для ключевых моделей, они всегда
    имеют приоритет и машинным переводом не перезаписываются;
  * у остальных моделей — машинный перевод английского description, который
    кэшируется в scripts/.translate-cache.json (ключ — sha1 английского текста).
    Перезапуск переводит только новые/изменённые строки;
  * пустая строка — QML показывает английский description (модель без описания
    в каталоге или перевод не удался).

Translation modes:
  python3 scripts/gen-stt-models.py --translate                     # локальный LibreTranslate
  python3 scripts/gen-stt-models.py --translate --engine lingva --url https://lingva.ml
  python3 scripts/gen-stt-models.py --translate --engine ollama --model qwen2.5:7b
Без --translate сеть не трогается: берётся только кэш (офлайн-перегенерация).

Confidence intervals and the upstream methodology/benchmarks blocks are dropped:
the app only shows the WER value and the RTF multipliers.

How to update:
  curl -L https://raw.githubusercontent.com/cjpais/Handy/main/catalog.json -o /tmp/opencode/catalog.json
  python3 scripts/gen-stt-models.py --translate /tmp/opencode/catalog.json assets/stt-models.json
  # then rebuild (the JSON is a compiled-in resource) and update the date below

Usage: gen-stt-models.py [--translate] [INPUT] [OUTPUT]
"""

import argparse
import hashlib
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

DEFAULT_INPUT = "/tmp/opencode/catalog.json"
DEFAULT_OUTPUT = "assets/stt-models.json"
DEFAULT_CACHE = str(Path(__file__).resolve().with_name(".translate-cache.json"))
SNAPSHOT_DATE = "2026-11-22"
SOURCE_URL = "https://github.com/cjpais/Handy"

ENGINE_URLS = {
    "libretranslate": "http://127.0.0.1:5000",
    "lingva": "https://lingva.ml",
    "ollama": "http://127.0.0.1:11434",
}

# Русские описания для моделей, которые реально интересны русскоязычному
# пользователю (все с русским языком + рекомендованные). Цифры — из самого
# каталога: языки, WER RU, RTF gpu/cpu, размер файла Q8_0. Коротко, до 60 знаков.
# Это ручные оверрайды: машинный перевод их не перезаписывает.
RU_DESCRIPTIONS = {
    "gigaam-v3-e2e-ctc": "Только русский: точнее всех и втрое легче Parakeet",
    "gigaam-v3-e2e-rnnt": "Только русский: чуть точнее CTC, но вдвое медленнее",
    "gigaam-v3-ctc": "Только русский, без пунктуации: самая быстрая",
    "gigaam-v3-rnnt": "Только русский, без пунктуации: RNNT-вариант",
    "parakeet-ultra": "25 европейских языков, быстрая и на CPU, и на GPU",
    "parakeet-tdt-0.6b-v3": "25 языков, быстрее Ultra при чуть большей ошибке",
    "whisper-large-v3": "Самая низкая ошибка на 100 языках, но медленная",
    "whisper-large-v3-turbo": "Почти как Large v3, вдвое легче и в 1,5 раза быстрее",
    "whisper-medium": "99 языков, средняя точность и скорость",
    "whisper-small": "Лёгкая и быстрая, ошибок больше, чем у medium",
    "whisper-base": "85 МБ, очень быстрая, но заметно больше ошибок",
    "canary-1b-v2": "25 европейских языков, тяжелее Parakeet Ultra",
    "qwen3-asr-0.6b": "30 языков, компактная, средняя точность",
    "qwen3-asr-1.7b": "Точная на 30 языках, но тяжёлая и медленная",
    "voxtral-mini-4b-realtime-2602":
        "Точная на 13 языках, но 4,7 ГБ и медленнее реального времени",
    "nemotron-3.5-asr-streaming-0.6b": "32 языка со стримингом, точность средняя",
    "parakeet-tdt-0.6b-v2": "Только английский: быстрая, 730 МБ",
}

# Короткие имена, которыми модели зовут в переписке/задачах.
RU_ALIASES = {
    "voxtral-mini-4b-realtime": "voxtral-mini-4b-realtime-2602",
}

CYRILLIC = re.compile(r"[\u0400-\u04FF]")

OLLAMA_PROMPT = (
    "Ты переводишь короткие описания моделей распознавания речи (ASR) для "
    "интерфейса приложения. Переведи на русский одной строкой, без кавычек и "
    "пояснений: "
)


def manual_description(model_id: str) -> str:
    key = RU_ALIASES.get(model_id.lower(), model_id.lower())
    return RU_DESCRIPTIONS.get(key, "")


def text_key(text: str) -> str:
    """Cache key: sha1 of the normalised English source text."""
    return hashlib.sha1(" ".join(text.split()).encode("utf-8")).hexdigest()


class TranslationError(Exception):
    pass


class Translator:
    """Thin client for LibreTranslate / Lingva / Ollama with retries."""

    def __init__(
        self,
        engine: str,
        url: str = "",
        model: str = "",
        timeout: float = 20.0,
        delay: float = 0.25,
        attempts: int = 3,
    ) -> None:
        self.engine = engine
        self.url = (url or ENGINE_URLS[engine]).rstrip("/")
        self.model = model
        self.timeout = timeout
        self.delay = delay
        self.attempts = attempts
        self.requests = 0

    def _fetch(self, request: urllib.request.Request) -> dict:
        last_error = ""
        for attempt in range(1, self.attempts + 1):
            try:
                with urllib.request.urlopen(request, timeout=self.timeout) as response:
                    self.requests += 1
                    return json.loads(response.read().decode("utf-8"))
            except urllib.error.HTTPError as error:
                last_error = f"HTTP {error.code}"
                if error.code != 429 and error.code < 500:
                    raise TranslationError(last_error) from error
            except (urllib.error.URLError, TimeoutError, OSError, ValueError) as error:
                last_error = str(error)
            if attempt < self.attempts:
                time.sleep(self.delay * 4 * attempt)
        raise TranslationError(f"{last_error} (после {self.attempts} попыток)")

    def translate(self, text: str) -> str:
        if self.engine == "libretranslate":
            payload = json.dumps(
                {"q": text, "source": "en", "target": "ru", "format": "text"}
            ).encode("utf-8")
            request = urllib.request.Request(
                f"{self.url}/translate",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            answer = self._fetch(request)
            return str(answer.get("translatedText", ""))
        if self.engine == "lingva":
            query = urllib.parse.quote(text, safe="")
            request = urllib.request.Request(f"{self.url}/api/v1/en/ru/{query}")
            answer = self._fetch(request)
            return str(answer.get("translation", ""))
        if self.engine == "ollama":
            payload = json.dumps(
                {
                    "model": self.model,
                    "prompt": OLLAMA_PROMPT + text,
                    "stream": False,
                    "options": {"temperature": 0},
                }
            ).encode("utf-8")
            request = urllib.request.Request(
                f"{self.url}/api/generate",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            answer = self._fetch(request)
            return str(answer.get("response", ""))
        raise TranslationError(f"unknown engine {self.engine}")


def load_cache(path: Path) -> dict:
    try:
        with path.open(encoding="utf-8") as handle:
            data = json.load(handle)
        return {str(key): str(value) for key, value in data.items() if value}
    except FileNotFoundError:
        return {}
    except (ValueError, OSError) as error:
        print(f"кэш {path} не читается ({error}), начинаю с пустого", file=sys.stderr)
        return {}


def save_cache(path: Path, cache: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        json.dump(cache, handle, ensure_ascii=False, indent=1, sort_keys=True)
        handle.write("\n")


def clean_translation(english: str, translated: str) -> str:
    """Reject unusable machine output: empty, echo, or no Cyrillic at all."""
    text = " ".join(translated.split())
    if not text:
        return ""
    if text.strip(" .!?;:—-").lower() == english.strip(" .!?;:—-").lower():
        return ""
    if not CYRILLIC.search(text):
        return ""
    if text.lower().startswith("переведи"):
        return ""
    # Ручные оверрайды — без точки в конце; выравниваем стиль машинных строк.
    if text.endswith(".") and not text.endswith(".."):
        text = text[:-1].rstrip()
    return text


def trimmed_model(model: dict, results: dict, description_ru: str) -> dict:
    result = results.get(model["id"], {})
    accuracy = result.get("accuracy", {}) or {}
    performance = result.get("performance", {}) or {}

    files = []
    for quant, entry in (model.get("files") or {}).items():
        files.append(
            {
                "quant": quant,
                "filename": entry.get("filename", ""),
                "size": int(entry.get("size", 0)),
                "sha256": entry.get("sha256", ""),
            }
        )

    return {
        "id": model["id"],
        "name": model.get("name", model["id"]),
        "description": model.get("description", ""),
        # Русский текст для UI; пусто — QML показывает английский description.
        "descriptionRu": description_ru,
        "repository": model.get("repository", ""),
        "revision": model.get("revision", ""),
        "license": model.get("license", ""),
        "family": model.get("family", ""),
        "parameters": model.get("parameters", ""),
        "languages": list(model.get("languages") or []),
        "capabilities": model.get("capabilities") or {},
        "quant": model.get("quant", ""),
        "curated": bool(model.get("curated", False)),
        "files": files,
        # WER in percent per language (FLEURS); missing language — no data.
        "wer": {lang: float(value.get("error")) for lang, value in accuracy.items()},
        # RTF multipliers: gpu = "accelerated" backend, cpu = plain CPU.
        "speed": {
            "gpu": performance.get("accelerated"),
            "cpu": performance.get("cpu"),
        },
    }


def translate_descriptions(
    models: list, translator: Translator | None, cache: dict, refresh: bool
) -> tuple[dict, dict]:
    """Return {model_id: descriptionRu} plus counters."""
    stats = {
        "manual": 0,
        "cached": 0,
        "translated": 0,
        "errors": 0,
        "uncached": 0,
        "no_source": 0,
    }
    translated_by_key = {}
    used_keys = set()
    result = {}

    for model in models:
        model_id = model["id"]
        manual = manual_description(model_id)
        if manual:
            result[model_id] = manual
            stats["manual"] += 1
            continue

        english = " ".join((model.get("description") or "").split())
        if not english:
            result[model_id] = ""
            stats["no_source"] += 1
            continue

        key = text_key(english)
        used_keys.add(key)

        if not refresh and cache.get(key):
            result[model_id] = cache[key]
            stats["cached"] += 1
            continue

        if key in translated_by_key:  # same English text in several models
            result[model_id] = translated_by_key[key]
            stats["cached"] += 1
            continue

        if translator is None:
            # Без --translate сеть не трогаем: строка остаётся без перевода.
            result[model_id] = ""
            stats["uncached"] += 1
            continue

        try:
            raw = translator.translate(english)
        except TranslationError as error:
            print(f"{model_id}: перевод не удался — {error}", file=sys.stderr)
            result[model_id] = ""
            stats["errors"] += 1
            if translator.delay:
                time.sleep(translator.delay)
            continue

        cleaned = clean_translation(english, raw)
        if cleaned:
            cache[key] = cleaned
            translated_by_key[key] = cleaned
            result[model_id] = cleaned
            stats["translated"] += 1
        else:
            print(f"{model_id}: перевод отклонён ({raw!r})", file=sys.stderr)
            result[model_id] = ""
            stats["errors"] += 1

        if translator.delay:
            time.sleep(translator.delay)  # keep the local instance under ~4 rps

    cache["__used__"] = used_keys
    return result, stats


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Собрать assets/stt-models.json из каталога Handy.",
    )
    parser.add_argument("input", nargs="?", default=DEFAULT_INPUT)
    parser.add_argument("output", nargs="?", default=DEFAULT_OUTPUT)
    parser.add_argument(
        "--translate",
        action="store_true",
        help="перевести description машинно (иначе — только кэш, без сети)",
    )
    parser.add_argument(
        "--engine",
        choices=sorted(ENGINE_URLS),
        default="libretranslate",
        help="движок перевода (по умолчанию libretranslate)",
    )
    parser.add_argument("--url", default="", help="базовый URL движка")
    parser.add_argument("--model", default="", help="модель Ollama")
    parser.add_argument("--cache", default=DEFAULT_CACHE, help="файл кэша переводов")
    parser.add_argument(
        "--refresh", action="store_true", help="перевести заново, игнорируя кэш"
    )
    parser.add_argument("--timeout", type=float, default=20.0, help="таймаут, с")
    parser.add_argument(
        "--delay", type=float, default=0.25, help="пауза между запросами, с"
    )
    args = parser.parse_args()

    source = Path(args.input)
    output = Path(args.output)
    cache_path = Path(args.cache)

    if args.translate and args.engine == "ollama" and not args.model:
        parser.error("--engine ollama требует --model")

    with source.open(encoding="utf-8") as handle:
        catalog = json.load(handle)

    cache = load_cache(cache_path)
    pending_keys = set(cache)

    translator = None
    if args.translate:
        translator = Translator(
            args.engine, args.url, args.model, timeout=args.timeout, delay=args.delay
        )

    results = catalog.get("results", {}) or {}
    raw_models = [
        model for model in catalog.get("models", []) if model.get("role") == "asr"
    ]
    raw_models.sort(key=lambda model: model["id"])

    descriptions, stats = translate_descriptions(
        raw_models, translator, cache, args.refresh
    )
    models = [
        trimmed_model(model, results, descriptions.get(model["id"], ""))
        for model in raw_models
    ]

    document = {
        "source": SOURCE_URL,
        "license": "MIT",
        "snapshotDate": SNAPSHOT_DATE,
        "catalogSchema": catalog.get("schema"),
        "note": "Generated by scripts/gen-stt-models.py — do not edit by hand.",
        "models": models,
    }

    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", encoding="utf-8") as handle:
        json.dump(document, handle, ensure_ascii=False, separators=(",", ":"))
        handle.write("\n")

    # Cache hygiene: keep only entries used by this catalog run (derived data).
    used = cache.pop("__used__", set())
    stale = [key for key in cache if key not in used]
    if args.translate:
        for key in stale:
            cache.pop(key, None)
        save_cache(cache_path, cache)

    size_kb = output.stat().st_size / 1024
    print(f"{output}: {len(models)} ASR models, {size_kb:.1f} KiB")

    # Опечатка в RU_DESCRIPTIONS (ключ, которого нет в каталоге) — молча
    # потерянный перевод, поэтому предупреждаем и роняем генерацию.
    catalog_ids = {model["id"].lower() for model in models}
    unknown = sorted(key for key in RU_DESCRIPTIONS if key not in catalog_ids)
    if unknown:
        print(f"unknown ids in RU_DESCRIPTIONS: {', '.join(unknown)}", file=sys.stderr)
        return 1

    translated = sum(1 for model in models if model["descriptionRu"])
    print(f"descriptionRu: {translated} of {len(models)} models")
    print(
        "ручные оверрайды: {manual}, из кэша: {cached}, переведено: {translated}, "
        "ошибок: {errors}, нет кэша: {uncached}, без английского описания: {no_source}".format(
            **stats
        )
    )
    if translator is not None:
        print(f"запросов к {args.engine}: {translator.requests}, кэш: {cache_path}")
        if stale:
            print(f"из кэша удалено устаревших записей: {len(stale)}")

    missing = [
        model["id"]
        for model in models
        if not model["descriptionRu"] and (model["description"] or "").strip()
    ]
    if missing:
        print(
            "ВНИМАНИЕ: без русского описания остались: " + ", ".join(missing),
            file=sys.stderr,
        )
        if stats["uncached"]:
            print(
                f"  {stats['uncached']} строк нет в кэше — запустите с --translate",
                file=sys.stderr,
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
