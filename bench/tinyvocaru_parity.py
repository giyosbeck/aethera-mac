"""Expected frontend output for the Swift tiny-voca-ru port (AetheraTests/RussianFrontendParityTests.swift).

    uv venv <scratch>/venv --python 3.13 && uv pip install -p <scratch>/venv numpy "onnxruntime==1.28.*"
    <scratch>/venv/bin/python -I bench/tinyvocaru_parity.py --src TVRU/src \
        --models models/tiny-voca-ru/frontend --out AetheraTests/Fixtures/tinyvocaru-parity.json

TVRU is a checkout of https://github.com/yilbegan/tiny-voca-ru at the commit pinned in
scripts/install-tiny-voca-ru.sh, with ``src/tiny_voca_ru/frontend/{*.py,data/*}``, ``infer.py`` and ``tests``
(its ``src`` folder is put on sys.path; nothing is installed). Its data files must equal the pinned copies in
models/tiny-voca-ru/frontend (checked by SHA-256 — the script stops otherwise).

The model learned the exact token ids and stress levels this Python frontend writes, so the Swift port is
checked against what the real ``synthesize()`` would send to the model, utterance by utterance: a stub subclass
of ``_BaseSynthesizer`` records every ``PhoneSequence`` instead of running the model (the model-side
``max_frames`` retry cannot happen there). Every case also keeps the stages in between — the normalised
sentences and their stressed text — so a difference shows where it starts.
Texts: every Russian string literal in the repo's tests, the owner's check sentences and the list below.
Also: words for the unknown-word accent model (accent.onnx) and numerals in every case and gender.

onnxruntime must be the minor version the app embeds (Vendor/sherpa-onnx: 1.28.x): accent.onnx is a
dynamically int8-quantised model, and onnxruntime 1.32 quantises differently — on the 5408 accent words of
2026-12-15 its logits differed from 1.28's on 242 (up to 0.35) and moved the stress of 4 made-up words, while
Python on 1.28.0 and the Swift port on the embedded 1.28.2 gave bit-identical logits on all 5408.
"""

from __future__ import annotations

import argparse
import ast
import hashlib
import json
import random
import re
import sys
from pathlib import Path

PINNED = ("stress.txt.gz", "accent.onnx")
ORT_MINOR = "1.28."
TEST_FILES = ("test_frontend.py", "test_g2p.py", "test_normalize.py", "test_stress.py")

OWNER = [
    "Готово. Я поставил таймер на десять минут.",
    "Сейчас в Ташкенте плюс восемнадцать, вечером обещают лёгкий дождь.",
    "Встреча в 14:30, батарея 87%, сообщение в Telegram я уже отправил.",
]

EXTRA = [
    # times
    "Будильник на 7:05.", "Встреча с 9:00 до 18:00.", "Сейчас 23:59:59.", "Поезд отходит в 0:15.",
    "В 21:01 начнётся фильм.", "Таймер: 00:30.", "Перерыв в 12:00", "Звонок в 25:61 не бывает.",
    # dates and years
    "Сегодня 15.12.2026.", "Родился 01.01.1990 г.", "Отчёт за 2026-12-15 готов.", "С 1 по 5 мая будут выходные.",
    "Это было 9 мая 1945 года.", "Встретимся 3-го марта.", "Сегодня 17 ноября.", "В 1999 году всё изменилось.",
    "В 2026 г. откроют станцию.", "В 1941–1945 гг. шла война.", "С 2010 по 2020 год.", "В 90-е годы было трудно.",
    "К 2030 году.", "В январе 2025 года.", "Срок до 31 декабря.", "20-21 июня пройдёт фестиваль.",
    # ordinals
    "Он занял 1-е место.", "Живу на 5 этаже.", "Это 3-й раз.", "На 2-м курсе.", "XXI век.", "В XIX веке.",
    "Пётр I основал город.", "При Екатерине II.", "Глава IV.", "Том II, страница 5.", "XV–XVI вв.",
    "5-летний план.", "2-хкомнатная квартира.", "100-летие города.",
    # percents, currency, units
    "Заряд 100%.", "Скидка 15%.", "Рост на 2,5%.", "В 15% случаев.", "Цена 1500 ₽.", "Стоит $20.", "€5 за кофе.",
    "Курс 12 500 сум.", "Перевёл 3 000 000 сум.", "Итого 99,99 руб.", "Стоимость 12,50 руб.", "Цена 5 млн рублей.",
    "Это 2 тыс. долларов.", "Потратили 1,5 млрд руб.", "Вес 5 кг.", "Расстояние 42 км.", "Скорость 60 км/ч.",
    "Ветер 5 м/с.", "Температура -5°C.", "На улице +18°.", "Влажность 87%.", "Объём 2 л.", "Диск на 512 ГБ.",
    "Файл 4 MB.", "Площадь 50 м².", "Частота 2,4 ГГц.", "Мощность 100 Вт.", "Напряжение 220 В.", "5 шт.",
    "Прошло 3 ч. 20 мин.", "Через 15 мин.", "Осталось 2 сек.", "Длина 75 см.", "Глубина 10 м от берега.",
    # phone numbers
    "Мой номер +7 (999) 123-45-67.", "Звоните 8 800 555-35-35.", "Телефон 89991234567.", "Код 123-45-67.",
    "+998 90 123 45 67", "Тел. +7 495 123-45-67.",
    # decimals, negatives, fractions, big numbers
    "Пи равно 3,14.", "Число 0,001.", "Было -15 градусов.", "Минус 3.", "Ответ: 3/4.", "Дом 5/2.", "1/2 стакана.",
    "Версия 1.2.3 вышла.", "Население 146 000 000 человек.", "Это 1000000 шагов.", "Счёт 007.",
    "Число 1234567890123456.", "Число 12345678901234567890.", "Ровно 1000000000000000 человек.",
    "Сумма 2000000000000000 рублей.", "Цифры 9999999999999999999999999 штук.", "0,0000000000000001 км.",
    "10^6 операций.", "Счёт 3:2.", "Примерно ~5 минут.", "Около ≈10 км.", "Размер 1920x1080.", "2×2=4.",
    "1½ часа.", "Ещё ¾ пути.",
    # abbreviations and initials
    "А. С. Пушкин родился в Москве.", "Т.е. всё готово.", "И т.д. и т.п.", "Ул. Ленина, д. 5, кв. 12.",
    "Г. Москва.", "См. рис. 3.", "Проф. Иванов.", "Им. Пушкина.", "До н. э.", "Это ФСБ.", "Это МИД.",
    "СССР распался.", "ЭТО ОЧЕНЬ ВАЖНО.", "В ООН и НАТО.", "№ 5.", "§ 3.", "Г-н Иванов.", "Около 5 т.",
    # Latin words and brands
    "Открой Gmail.", "Включи YouTube.", "Новый iPhone.", "Скачай на MacBook.", "Напиши в WhatsApp.",
    "Ищу в Google.", "Это AI.", "Модель GPT-4.", "Файл MP3.", "Видео 4K.", "Сайт example.com.", "Привет, world!",
    "Spotify играет.", "Пароль от Wi-Fi.", "Ту-154.", "COVID-19.", "OpenAI выпустила ChatGPT.", "Steve Jobs.",
    "Сервис Notion.", "Mixed Мир текст.", "Pyccкий текст.", "Привет, Claude.",
    # ё vs е, homographs, hyphens
    "Всё хорошо.", "Все пришли.", "Ещё раз.", "Елка и ёлка.", "Замок на двери.", "Старинный замок.",
    "Договор подписан.", "Он позвонит завтра.", "Кто-то пришёл.", "Давай-ка начнём.", "Из-за дождя.",
    "Как-нибудь потом.", "Северо-западный ветер.", "Мне не было скучно.", "Я не был там.", "Иван Иванович пришёл.",
    "Дмитрий Андреевич здесь.", "Алексеевна позвонила.", "За́мок старый.", "Он сказал: «Готово!»",
    # quotes, dashes, ellipses, punctuation
    "Он сказал — «да».", "Ну... ладно.", "Что?!", "Правда?..", "Подожди…", "(Пауза.)", "Так — и всё.",
    "«Ёлки-палки», — сказал он.", "Да; нет: может быть.", "Слово - слово.", "Всё!!!", "Ну и ну?!!",
    "'Цитата'", "Текст [в скобках] и {фигурных}.", "Конец", "конец предложения без точки",
    "первое предложение. второе с маленькой", "Т. е. так.",
    # assistant replies
    "Открываю загрузки.", "Напомню в восемь утра.", "Заряд батареи 84 процента, идёт зарядка.",
    "Таймер на 5 минут запущен.", "Громкость 50%.", "Включаю музыку.", "Ставлю на паузу.", "Сообщение отправлено.",
    "Не удалось найти файл.", "Подключите ИИ в настройках.", "Сейчас 18:45.", "Сегодня вторник, 15 декабря.",
    "Завтра обещают до -3°C и снег.", "У вас 3 новых письма.", "Письмо от Анны пришло в 9:12.",
    "Напоминание: позвонить маме.", "Открываю Safari.", "Закрываю окно.", "Свободно 120 ГБ на диске.",
    "Курс доллара 12 650 сум.", "Хорошо, сделаю.", "Не понял, повторите, пожалуйста.", "Готово!",
    "Отправить сообщение Ивану?", "Да или нет?", "Удаляю 5 файлов. Подтвердите.", "Батарея заряжена на 100%.",
    "Wi-Fi подключён.", "Bluetooth выключен.", "Найдено 12 результатов.", "Встреча через 15 минут.",
    "Пробки 7 баллов.", "Следующая песня: «Кино — Группа крови».", "Я — Aethera, ваш помощник.",
    # odd input
    "", "   ", "!!!", "…", ".", "—", "🙂", "😀 привет 😀", "1️⃣ первый", "Привет👋мир", "٣ яблока", "ⅻ",
    "привет", "ПРИВЕТ", "е́", "а́", "Tab\tи\nновая строка", "﻿Начало", "Обычный пробел",
    "Ъ", "ьъ", "Ййй", "аааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааааа",
    "К", "В", "И", "А.", "Т.", "мг", "км", "тыс.", "млн", "руб.", "5", "15", "2026", "3,5", "-", "+", "%", "$",
]

LONG_WORDS = " ".join(
    ["раз", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять"] * 12
)
LONG = [
    # one sentence over 500 phones, no clause marks: halves by words
    "Это очень длинное предложение " + LONG_WORDS + " и оно всё ещё продолжается без единой запятой.",
    # clause marks: split after commas
    ", ".join(["Мы прошли по длинной улице мимо старого парка и большого театра"] * 12) + ".",
    # a mix of numbers in a long sentence
    "Сегодня в 9:00, в 12:30, в 15:45 и в 18:00 были встречи; " * 8 + "всё.",
    # one "word" too long for the model: Python gives up with ValueError
    "а" * 600 + ".",
    "Длинное слово " + "ба" * 300 + " тут.",
]


def test_literals(tests: Path) -> list[str]:
    found: set[str] = set()
    for name in TEST_FILES:
        tree = ast.parse((tests / name).read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                if re.search("[а-яёА-ЯЁ]", node.value):
                    found.add(node.value)
    return sorted(found)


def accent_words(lexicon: dict, fold, rng: random.Random) -> list[str]:
    """Out-of-vocabulary words for accent.onnx: made-up ones, dictionary words with one letter changed, and the
    edges (no vowel, ё, over the 58-letter limit)."""
    letters = "абвгдежзийклмнопрстуфхцчшщъыьэюяё"
    vowels = "аеёиоуыэюя"
    out: set[str] = set()
    keys = sorted(lexicon)
    while len(out) < 2500:
        n = rng.randint(2, 16)
        word = "".join(rng.choice(letters) for _ in range(n))
        if any(c in vowels for c in word) and fold(word) not in lexicon:
            out.add(word)
    for key in rng.sample(keys, 3000):
        if "-" in key or len(key) < 3:
            continue
        i = rng.randrange(len(key))
        word = key[:i] + rng.choice(letters) + key[i + 1 :]
        if fold(word) not in lexicon and any(c in vowels for c in word):
            out.add(word)
    out.update(["бзз", "хм", "пст", "ёжик" * 3, "аэропортовый", "оо", "я", "ё", "ыыы",
                "а" * 58, "а" * 59, "б" * 30 + "а", "щ" * 57 + "е", "нейросетевой", "телеграмный", "айфоновский"])
    return sorted(out)


NUMBERS = [0, 1, 2, 3, 4, 5, 7, 10, 11, 12, 14, 19, 20, 21, 22, 30, 40, 42, 50, 90, 99, 100, 101, 111, 200, 234,
           300, 400, 500, 999, 1000, 1001, 2000, 2021, 2026, 4000, 5000, 10000, 11000, 21000, 100000, 1000000,
           2000000, 5000001, 1000000000, 1234567890, 10**12, 3 * 10**12 + 7]


def numeral_section(numbers) -> list:
    rows = []
    for n in NUMBERS:
        for case in numbers.CASES:
            row = [n, case]
            for gender, animate, plural in (("m", False, False), ("f", False, False), ("n", False, False),
                                            ("m", True, False), ("m", False, True), ("m", True, True)):
                row.append(numbers.cardinal(n, case, gender, animate, plural))
            for gender, plural, animate in (("m", False, False), ("f", False, False), ("n", False, False),
                                            ("m", True, False), ("m", False, True), ("m", True, True)):
                row.append(numbers.ordinal(n, case, gender, plural, animate))
            rows.append(row)
    for whole, part in (("3", "05"), ("0", "5"), ("12", "50"), ("1", "1"), ("21", "001"), ("2", "")):
        for case in numbers.CASES:
            rows.append([f"{whole},{part}", case, numbers.decimal(whole, part, case)])
    for num, den in ((1, 2), (3, 4), (2, 3), (1, 100), (21, 100), (5, 8)):
        for case in numbers.CASES:
            rows.append([f"{num}/{den}", case, numbers.fraction(num, den, case)])
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True, help="tiny-voca-ru checkout's src folder")
    parser.add_argument("--models", default="models/tiny-voca-ru/frontend")
    parser.add_argument("--out", default="AetheraTests/Fixtures/tinyvocaru-parity.json")
    args = parser.parse_args()
    src = Path(args.src).resolve()
    data = src / "tiny_voca_ru" / "frontend" / "data"
    for name in PINNED:
        theirs = hashlib.sha256((data / name).read_bytes()).hexdigest()
        ours = hashlib.sha256((Path(args.models) / name).read_bytes()).hexdigest()
        if theirs != ours:
            sys.exit(f"{name}: the checkout's data ({theirs}) is not the pinned copy ({ours})")
    sys.path.insert(0, str(src))

    import numpy as np
    import onnxruntime
    if not onnxruntime.__version__.startswith(ORT_MINOR):
        sys.exit(f"onnxruntime {onnxruntime.__version__}: use {ORT_MINOR}* (the version the app embeds), see above")
    from tiny_voca_ru import infer
    from tiny_voca_ru.frontend import accentuate, ensure_terminal_punctuation, normalize, numbers, split_sentences
    from tiny_voca_ru.frontend import stress as stress_module

    class Recorder(infer._BaseSynthesizer):
        """synthesize() as shipped, with the model replaced by a recorder (no max_frames retry)."""

        sample_rate = 24000
        voices = ("F", "M")
        max_tokens = 512
        max_frames = 3000

        def speak_utterance(self, phones, **_):
            return np.zeros(1, dtype=np.float32)

    predicted: dict[str, str | None] = {}
    original_predict = stress_module._predict

    def recording_predict(word: str):
        result = original_predict(word)
        predicted[word] = result
        return result

    stress_module._predict = recording_predict
    recorder = Recorder()
    texts = OWNER + test_literals(src.parent / "tests") + EXTRA + LONG
    cases = []
    for text in texts:
        case: dict = {"text": text}
        try:
            sentences = []
            for raw in split_sentences(ensure_terminal_punctuation(text)):
                sentences.extend(split_sentences(normalize(raw)))
            case["sentences"] = sentences
            accented = []
            for sentence in sentences:
                try:
                    accented.append(accentuate(sentence, "lite", "none"))
                except ValueError as error:
                    accented.append({"error": type(error).__name__})
            case["accented"] = accented
        except Exception as error:  # noqa: BLE001 — the port must fail where Python fails
            case["sentences_error"] = type(error).__name__
        try:
            result = recorder.synthesize(text)
            case["utterances"] = [[list(u.ids), list(u.stress)] for u in result.utterances]
        except Exception as error:  # noqa: BLE001
            case["error"] = type(error).__name__
        cases.append(case)

    rng = random.Random(20261215)
    lexicon = stress_module._lexicon()
    for word in accent_words(lexicon, stress_module.fold, rng):
        recording_predict(word)
    fixture = {
        "source": "yilbegan/tiny-voca-ru@ce5da767253437bc7dba4c1bf1d6cfc11091b865",
        "onnxruntime": onnxruntime.__version__,
        "cases": cases,
        "accent": [[w, predicted[w]] for w in sorted(predicted)],
        "numerals": numeral_section(numbers),
    }
    Path(args.out).write_text(json.dumps(fixture, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    errors = sum(1 for c in cases if "error" in c)
    print(f"{len(cases)} cases ({errors} raise in Python), {len(predicted)} accent words, "
          f"{len(fixture['numerals'])} numeral rows")


if __name__ == "__main__":
    main()
