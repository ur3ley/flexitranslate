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

descriptionRu — ручной перевод описания (RU_DESCRIPTIONS ниже) для моделей, интересных
русскоязычному пользователю; пустая строка — QML показывает английский description.

Confidence intervals and the upstream methodology/benchmarks blocks are dropped:
the app only shows the WER value and the RTF multipliers.

How to update:
  curl -L https://raw.githubusercontent.com/cjpais/Handy/main/catalog.json -o /tmp/catalog.json
  python3 scripts/gen-stt-models.py /tmp/catalog.json assets/stt-models.json
  # then rebuild (the JSON is a compiled-in resource) and update the date below

Usage: gen-stt-models.py [INPUT] [OUTPUT]
"""

import json
import sys
from pathlib import Path

DEFAULT_INPUT = "/tmp/opencode/catalog.json"
DEFAULT_OUTPUT = "assets/stt-models.json"
SNAPSHOT_DATE = "2026-11-22"
SOURCE_URL = "https://github.com/cjpais/Handy"

# Русские описания для моделей, которые реально интересны русскоязычному
# пользователю (все с русским языком + рекомендованные). Цифры — из самого
# каталога: языки, WER RU, RTF gpu/cpu, размер файла Q8_0. Коротко, до 60 знаков.
# Остальные модели остаются с английским description от Handy.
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


def russian_description(model_id: str) -> str:
    key = RU_ALIASES.get(model_id.lower(), model_id.lower())
    return RU_DESCRIPTIONS.get(key, "")


def trimmed_model(model: dict, results: dict) -> dict:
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
        "descriptionRu": russian_description(model["id"]),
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


def main() -> int:
    source = Path(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_INPUT)
    output = Path(sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUTPUT)

    with source.open(encoding="utf-8") as handle:
        catalog = json.load(handle)

    results = catalog.get("results", {}) or {}
    models = [
        trimmed_model(model, results)
        for model in catalog.get("models", [])
        if model.get("role") == "asr"
    ]
    models.sort(key=lambda model: model["id"])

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
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
