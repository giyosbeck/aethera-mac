#!/usr/bin/env bash
# Regenerates the synthetic RU/EN test clips used by bench/ (16 kHz mono WAV) with macOS system voices.
set -euo pipefail
mkdir -p "$(dirname "$0")/audio" && cd "$(dirname "$0")/audio"
mk(){ say -v "$1" -o "$2.aiff" "$3" && afconvert -f WAVE -d LEI16@16000 -c 1 "$2.aiff" "$2.wav" && rm "$2.aiff"; }
mk Daniel en_cmd    "Jarvis, remind me at five pm to call Akmal about the contract."
mk Milena ru_cmd    "Джарвис, напомни мне завтра в девять позвонить маме."
mk Daniel en_long   "Good morning. Today you have three meetings, the first one at ten with the design team, then lunch with an investor, and a product demo at four in the afternoon."
mk Milena ru_long   "Доброе утро. Сегодня у вас три встречи: в десять с командой дизайна, потом обед с инвестором и демонстрация продукта в четыре часа дня."
mk Daniel en_nowake "The weather was nice yesterday, so we walked to the park and talked about travel plans, cars, music and the new office downtown."
mk Milena ru_nowake "Вчера была хорошая погода, мы гуляли в парке и говорили о путешествиях, машинах, музыке и новом офисе в центре."
