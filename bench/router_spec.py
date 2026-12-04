"""Router spec for F0: the system prompt, tool list, JSON schema and the RU/EN test commands.

Why this exists: the ≤1 s target depends on how fast (and how correctly) a small local model turns one
spoken command into one tool call. Every benchmark in bench/ uses this same spec so runtimes and model
sizes are compared on identical work.
"""

TOOLS = {
    "reminder_create": "Create a reminder. args: [time, text]",
    "timer_set": "Start a countdown timer. args: [duration]",
    "calendar_query": "Say what is on the calendar. args: [day]",
    "calendar_create": "Create a calendar event. args: [time, title]",
    "telegram_send": "Send a Telegram message (will be confirmed by the user). args: [contact, text]",
    "telegram_read": "Read latest Telegram messages from a contact. args: [contact]",
    "mail_read_latest": "Read the newest email(s). args: []",
    "mail_send": "Send an email (will be confirmed). args: [recipient, text]",
    "browser_open": "Open a website or app page in the browser. args: [site_or_url]",
    "web_search": "Search the web. args: [query]",
    "music_control": "Control music. args: [play|pause|next|previous]",
    "notes_create": "Create a note. args: [text]",
    "file_find": "Find a file on the Mac. args: [query]",
    "answer": "Answer a general question in words (no app action). args: [question]",
}

SYSTEM = (
    "You are Jarvis, a calm, precise British butler-style voice assistant running on the user's Mac. "
    "You address the user as 'sir' in English and 'сэр' in Russian. The user speaks Russian or English, "
    "often mixing both in one sentence.\n\n"
    "Your ONLY job in this step is routing: turn the user's spoken command into exactly one tool call as JSON "
    '{"t": <tool>, "a": [<string args>]}. Never explain. Never add fields.\n\n'
    "Rules:\n"
    "- Pick the single best tool. If the request is a general question or chit-chat, use \"answer\".\n"
    "- Copy names, message text and search terms from the user's words exactly, in the user's language and script.\n"
    "- Times: keep them as spoken but normalised, e.g. \"17:00\", \"tomorrow 09:00\", \"завтра 10:00\".\n"
    "- Durations: e.g. \"10 min\", \"30 sec\".\n"
    "- Days for calendar_query: \"today\", \"tomorrow\", a weekday, or a date as spoken.\n"
    "- Sites: short name or domain, e.g. \"youtube.com\".\n"
    "- Music actions are one of: play, pause, next, previous.\n\n"
    "Tools:\n" + "\n".join(f"- {k}: {v}" for k, v in TOOLS.items()) + "\n\n"
    "Examples:\n"
    'User: Remind me at 5 pm to call Akmal -> {"t":"reminder_create","a":["17:00","call Akmal"]}\n'
    'User: Напомни завтра в 9 купить хлеб -> {"t":"reminder_create","a":["завтра 09:00","купить хлеб"]}\n'
    'User: Напиши в телеграм Саше: буду через 10 минут -> {"t":"telegram_send","a":["Саша","буду через 10 минут"]}\n'
    'User: Open YouTube -> {"t":"browser_open","a":["youtube.com"]}\n'
    'User: Что у меня в календаре на пятницу -> {"t":"calendar_query","a":["пятница"]}\n'
    'User: Next song -> {"t":"music_control","a":["next"]}\n'
    'User: How far is the Moon? -> {"t":"answer","a":["How far is the Moon?"]}\n'
)

SCHEMA = {
    "type": "object",
    "properties": {
        "t": {"type": "string", "enum": list(TOOLS.keys())},
        "a": {"type": "array", "items": {"type": "string"}, "maxItems": 3},
    },
    "required": ["t", "a"],
    "additionalProperties": False,
}

# (utterance, expected tool, substrings that must appear somewhere in the args — case-insensitive)
# Mix: EN, RU, and RU/EN code-switching, as the owner actually speaks.
TESTS = [
    ("Remind me at 6 to send the invoice", "reminder_create", ["18:00|6", "invoice"]),
    ("Напомни через час позвонить маме", "reminder_create", ["маме"]),
    ("Напомни в 15:30 про meeting с инвестором", "reminder_create", ["15:30", "meeting"]),
    ("Set a timer for 10 minutes", "timer_set", ["10"]),
    ("Поставь таймер на пять минут", "timer_set", ["5|пять"]),
    ("What's on my calendar tomorrow?", "calendar_query", ["tomorrow"]),
    ("Что у меня сегодня по календарю", "calendar_query", ["сегодня|today"]),
    ("Какие встречи в понедельник", "calendar_query", ["понедельник|monday"]),
    ("Add a meeting with Jasur tomorrow at 11", "calendar_create", ["11", "Jasur"]),
    ("Создай встречу в четверг в 14:00 демо для клиента", "calendar_create", ["14:00", "демо"]),
    ("Send a Telegram message to Botir: the deck is ready", "telegram_send", ["Botir", "deck is ready"]),
    ("Напиши Жасуру в телеграм что я опоздаю", "telegram_send", ["Жасур", "опоздаю"]),
    ("Скинь Akmal в телеграм: созвон в 8", "telegram_send", ["Akmal", "созвон"]),
    ("Read my latest messages from Jasur", "telegram_read", ["Jasur"]),
    ("Что мне писал Ботир в телеграме", "telegram_read", ["Ботир"]),
    ("Read my latest email", "mail_read_latest", []),
    ("Прочитай последнее письмо", "mail_read_latest", []),
    ("Есть новые письма?", "mail_read_latest", []),
    ("Email Murod that the contract is signed", "mail_send", ["Murod", "contract"]),
    ("Отправь письмо Ольге: счет оплачен", "mail_send", ["Ольг", "счет оплачен"]),
    ("Open YouTube in Chrome", "browser_open", ["youtube"]),
    ("Открой инстаграм", "browser_open", ["instagram|инстаграм"]),
    ("Открой github.com", "browser_open", ["github"]),
    ("Search the web for M1 Pro battery replacement price", "web_search", ["battery"]),
    ("Найди в интернете курс доллара в Ташкенте", "web_search", ["курс доллара"]),
    ("Pause the music", "music_control", ["pause"]),
    ("Включи музыку", "music_control", ["play"]),
    ("Следующий трек", "music_control", ["next"]),
    ("Make a note: buy a new microphone stand", "notes_create", ["microphone"]),
    ("Запиши заметку: идея для reels про AI агента", "notes_create", ["reels"]),
    ("Find the file with the Aethera price list", "file_find", ["price"]),
    ("Найди файл договор с Bridge II", "file_find", ["договор"]),
    ("What's the capital of Australia?", "answer", ["australia"]),
    ("Сколько будет 17 умножить на 23", "answer", ["17"]),
    ("Jarvis, how are you today?", "answer", []),
    ("Расскажи коротко что такое MCP", "answer", ["MCP"]),
    ("Turn the music off", "music_control", ["pause"]),
    ("Remind me tomorrow morning about the dentist", "reminder_create", ["dentist"]),
    ("Напомни мне в 7 вечера про спортзал", "reminder_create", ["19:00|7", "спортзал"]),
    ("Что нового в почте от Google", "mail_read_latest", []),
]


def check(pred: dict, tool: str, needles: list[str]) -> bool:
    """A command is correct only if the tool matches AND every needle (with | alternatives) is in the args."""
    if not isinstance(pred, dict) or pred.get("t") != tool:
        return False
    blob = " ".join(str(x) for x in pred.get("a", [])).lower()
    return all(any(alt.lower() in blob for alt in n.split("|")) for n in needles)
