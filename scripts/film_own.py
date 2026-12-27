#!/usr/bin/env python3
"""Aethera's own looks and their sample scenes, put in front of the collected ones in Aethera/Resources/Film.

Usage: python3 scripts/film_own.py        (run it again after scripts/film_styles.py)
"""
import json
import pathlib

from film_styles import FONTS, contrast, light, mix

FILM = pathlib.Path(__file__).resolve().parent.parent / "Aethera/Resources/Film"

# id | names en, uz, ru | what is seen en, uz, ru | bg ink accent accent2 | backdrop motion layout font plate mark flags | suits | how to draw
LOOKS = """
aethera-day | Aethera day | Aethera kunduzi | Aethera: день | White space, brand blue, and a globe turning at the edge. | Oq fon, brend koʻki va chetda aylanayotgan globus. | Белый фон, фирменный синий и глобус, который вращается у края. | #FFFFFF #0B0B1E #0000FE #FF402D | globe assemble left sf none box | Company news | White ground, near-black words, brand blue #0000FE for the one thing that matters, red #FF402D only as a small solid shape. Thin blue meridians, circles and arcs. Exact, airy, a lot of empty space.
aethera-night | Aethera night | Aethera tuni | Aethera: ночь | Deep night, light blue lines, one red point. | Tungi fon, och koʻk chiziqlar va bitta qizil nuqta. | Глубокая ночь, голубые линии и одна красная точка. | #06061A #FFFFFF #8C95FF #FF402D | globe drop center sf none glow | Launches | Almost black blue ground, white words, pale blue lines of a wire globe, one small red point that travels. Things glow a little where they are active.
aethera-blue | Aethera blue | Aethera koʻki | Aethera: синий | The whole frame in brand blue with white letters. | Butun kadr brend koʻkida, oq harflar bilan. | Весь кадр в фирменном синем, белые буквы. | #0000FE #FFFFFF #FFB3AA #3D3DFF | orbits block low sansblack none - caps | Slogans | Solid brand blue #0000FE from edge to edge, huge white capitals, pale coral for the key thing. Flat shapes, no shadows, no gradients.
atlas | Ikat silk | Atlas | Шёлк-икат | Khan-atlas silk runs along the edges, thread by thread. | Chetlarda xonatlas mato, har ipi alohida. | По краям течёт хан-атлас, каждая нить отдельно. | #FFF8EC #24102F #B5124F #F2A900 | atlas weave center bodoni none under | Fashion and craft | Cream ground with ikat silk at the edges: crimson, amber and plum lozenges whose edges are frayed thread by thread. Shapes have the same feathered, dyed edge. Words are woven in from above and below.
adras | Night ikat | Tungi adras | Ночной адрас | The same silk at night, in amber and pink. | Oʻsha mato tunda: qahrabo va pushti ranglarda. | Тот же шёлк ночью, в янтаре и розовом. | #1B0D2B #FFF6E8 #FFC43D #E0348B | atlas weave center didot none - | Weddings, evenings | Plum-black ground, ikat lozenges in amber and hot pink with frayed edges, ivory words. Rich, dark and festive.
girih | Girih stars | Girih | Гирих | Eight-pointed stars of a tiled wall, with light running over them. | Koshin devordagi sakkiz qirrali yulduzlar, ustidan nur yuradi. | Восьмиконечные звёзды изразцовой стены, по ним бежит свет. | #0A2744 #FFFFFF #F4C95D #2F9C95 | girih assemble center copper none - caps | History, big ideas | Deep blue tiled wall, gold lines of eight-pointed stars and crosses that fit together exactly, turquoise fills. Everything drawn is built of the same angles, 45 and 90 degrees, and pieces fly together into a pattern.
registon | Registan | Registon | Регистан | Turquoise tiles on white in morning light. | Oq fonda feruza koshinlar, tonggi yorugʻlik. | Бирюзовые изразцы на белом, утренний свет. | #F4FAF8 #0C2B33 #007A87 #E0A030 | girih iris top optima none under | Travel, cities | White ground, turquoise #007A87 geometry, a little gold. Arches, domes and stars as clean flat outlines. Calm and bright; pictures open like an iris.
suzani | Suzani | Suzani | Сюзане | Embroidered suns turn slowly in the corners. | Burchaklarda kashta quyoshlari sekin aylanadi. | В углах медленно вращаются вышитые солнца. | #FCF4E4 #3A1010 #B01F2C #2F6B4F | suzani gather center cochin none - | Home, family, food | Unbleached cotton ground, big embroidered suns in madder red with green petals and vines. Drawn things look stitched: short parallel strokes, round petals, no sharp corners.
rishton | Rishton plate | Rishton | Риштан | A blue painted plate, ring inside ring. | Koʻk naqshli lagan, halqa ichida halqa. | Синее расписное блюдо, круг в круге. | #F7FBFF #0B2350 #1457B8 #2AA5BF | kosa iris top palatino none under | Craft, food | White glaze, cobalt and turquoise brushwork, rings of petals inside one another. Everything is round and painted by hand, and opens from its centre.
bozor | Bazaar | Bozor | Базар | A striped stall roof above, lamps on a string below. | Tepada yoʻl-yoʻl soyabon, pastda chiroqlar tizmasi. | Сверху полосатый навес, снизу гирлянда ламп. | #FFF9EC #2B1A0A #C8321E #F0A81C | awning hang center round none marker | Shops, prices, offers | Warm cream, red and white striped awning, price tags that hang on strings and swing before they settle, crates, scales, paper bags. Friendly, a bit loud.
shamol | Wind | Shamol | Ветер | A field of needles turns with the wind. | Koʻrsatkichlar maydoni shamolga qarab buriladi. | Поле стрелок поворачивается по ветру. | #F2F4F7 #101820 #C8401A #14A098 | needles ripple left avenir none - | Change, trends | Pale grey ground, hundreds of small two-coloured needles all turning towards the thing that matters. Forces and directions are shown by how the field leans.
magnit | Iron filings | Magnit | Магнит | Iron filings line up between two poles. | Ikki qutb orasida temir qirindilari saf tortadi. | Железные опилки выстраиваются между двумя полюсами. | #0E0F13 #F5F5F5 #FF6B5E #4EA1FF | field gather center avenir none glow | Attention, clients | Graphite ground, fine grey filings along field lines, a red pole and a blue pole. Things attract, repel and line up; nothing moves without a cause.
siyoh | Ink in water | Siyoh | Чернила в воде | Drops of ink open slowly in clear water. | Siyoh tomchilari tiniq suvda sekin yoyiladi. | Капли чернил медленно раскрываются в чистой воде. | #FBFAF6 #14213D #3A3FC4 #7B2CBF | ink ripple center georgia none - slant | Thoughts, poems | Paper white, blue and violet ink clouds that spread and thin out at their edges. Shapes appear as if ink ran into them. Quiet, slow, few words.
sahro | Dunes | Sahro | Дюны | Warm dunes that the wind combs, under a low sun. | Shamol taraydigan iliq qumtepalar va past quyosh. | Тёплые дюны, расчёсанные ветром, под низким солнцем. | #FFEFD9 #4A1F10 #B23F14 #F2A65A | dunes lift top futura none - | Journeys, patience | Peach sky, layered dunes from amber to terracotta with fine wind lines, one low sun. Long shadows, wide horizontals, small figures in a big space.
lenta | Ribbon | Lenta | Лента | A two-coloured ribbon turns over as it flies. | Ikki rangli lenta uchib, agʻdarilib oʻtadi. | Двухцветная лента переворачивается в полёте. | #FFFFFF #14101F #D81B72 #6D28D9 | ribbon unfold center avenirblack none - | Beauty, events | White ground, one long satin ribbon, pink on one side and violet on the other, that folds, loops and ties things together. Everything drawn is made of that ribbon.
linza | Liquid glass | Suyuq shisha | Жидкое стекло | Glass lenses float over a printed grid and enlarge it. | Shisha linzalar nuqtali toʻr ustida suzib, uni kattalashtiradi. | Стеклянные линзы плывут над сеткой точек и увеличивают её. | #EAF0FB #0E1A33 #1552E0 #8FB4FF | lens iris center sf glass - | Apps, products | Pale blue ground with a fine dot grid. Clear glass discs and pills with a bright rim that bend and enlarge what lies under them. Soft light from the upper left, no hard edges.
linza-tun | Dark glass | Tungi shisha | Тёмное стекло | The same glass at night, with a blue rim. | Oʻsha shisha tunda, koʻk hoshiya bilan. | То же стекло ночью, с синим ободком. | #0B0D1C #FFFFFF #9DB2FF #4C5BD4 | lens blur center sf glass gradient | Technology | Near-black blue ground with a faint dot grid. Glass discs with a cold bright rim that enlarge what lies under them. Quiet, precise.
orbita | Orbits | Orbita | Орбиты | Planets keep their tilted paths around the words. | Sayyoralar soʻzlar atrofida qiya yoʻlidan aylanadi. | Планеты идут по наклонным орбитам вокруг слов. | #0A0B1E #FFFFFF #FFB84D #6C8CFF | orbits drop center futura none - | Systems, teams | Night blue, thin tilted ellipses, small solid planets in amber and blue with a short bright trail. Parts of a system circle what holds them together.
yomgir | Rain | Yomgʻir | Дождь | Rain falls, and rings open on the wet street. | Yomgʻir yogʻadi, hoʻl koʻchada halqalar ochiladi. | Идёт дождь, на мокрой улице расходятся круги. | #0F1A25 #EAF4FF #6FD3FF #35607F | rain drop low avenir none - | Drama, news | Dark slate, thin slanted rain, pale cyan reflections on wet ground. Things fall, land and send out rings. Cinematic and lonely.
origami | Origami | Origami | Оригами | Folded paper that catches the light as it moves. | Buklangan qogʻoz, har harakatda yorugʻlik oʻynaydi. | Сложенная бумага ловит свет при каждом движении. | #FDF6F0 #22223B #C2431A #F4A259 | folds unfold center optima none - | How things are made | Off-white paper folded into flat triangles, each lit a little differently, terracotta and apricot. Objects unfold from a flat sheet along straight creases; never a curve.
parda | Theatre | Parda | Театр | A velvet curtain, gold fringe and one lamp. | Baxmal parda, zarhal hoshiya va bitta chiroq. | Бархатный занавес, золотая кайма и один прожектор. | #1B0710 #FFF3DF #F0C05A #8E1430 | curtain shutter center didot none - | Stories, premieres | Dark stage between heavy crimson velvet curtains with gold fringe, one warm spotlight. Objects stand in the light like props and leave to the sides.
tablo | Departures board | Tablo | Табло | Flaps turn over letter by letter. | Harflar bitta-bitta agʻdarilib yoziladi. | Буквы перекидываются одна за другой. | #14161A #F5F5F0 #FFC72C #2A2F38 | board flap center menlos none - caps | Schedules, news | Charcoal split-flap board, off-white capitals, one yellow row. Every change is a flap that turns over. Rows and columns only, everything on the grid.
choyxona | Neon teahouse | Neon choyxona | Неоновая чайхана | A sign that flickers on over a patterned wall. | Naqshli devor ustida miltillab yonadigan yozuv. | Вывеска мигает и загорается на узорной стене. | #140A22 #FFF5FB #FF6BAA #3DF5E0 | girih neon center round none glow | Evenings, music | Dark violet wall with faint star patterns, glass tubes of pink and turquoise neon that flicker before they stay on: a teapot, a bowl, steam, letters. Light spills on what is near.
kubik | Paint block | Boʻyoq | Краска | A block of paint runs over every word and leaves it. | Har soʻz ustidan boʻyoq yugurib oʻtadi. | По каждому слову пробегает блок краски и открывает его. | #F7E04B #161616 #B81D1D #1D3557 | shapes block left sansblack none - caps | Bold statements | Flat yellow, black capitals, red and navy blocks that slide along straight lines and uncover what is under them. Hard edges, no shadows, no curves.
paxta | Cotton | Paxta | Хлопок | Cotton bolls drift down in a pale sky. | Och osmonda paxta chanoqlari ohista tushadi. | В светлом небе плавно опускаются коробочки хлопка. | #D9E9F4 #123047 #24603F #FFFFFF | paxta ripple center iowan none - | Harvest, nature | Pale sky blue, soft white cotton bolls with green sepals drifting down, navy words. Everything is light, round and slow, and lands softly.
"""

SAMPLES = [
    ("title", "idea", "Where does an *idea* come from?", "*Gʻoya* qayerdan keladi?", "Откуда берётся *идея*?"),
    ("statement", "leak", "Money *leaks* quietly", "Pul jimgina *oqib ketadi*", "Деньги *утекают* незаметно"),
    ("statement", "plant", "Small steps *grow*", "Kichik qadamlar *oʻsadi*", "Малые шаги *растут*"),
    ("title", "rocket", "Time to *launch*", "*Boshlash* vaqti keldi", "Пора *запускать*"),
    ("statement", "scale", "Is it *worth* the price?", "Narxiga *arziydimi*?", "Стоит ли оно *своей цены*?"),
    ("statement", "gears", "One part *moves* the next", "Biri ikkinchisini *yurgizadi*", "Одно *двигает* другое"),
    ("title", "target", "One clear *goal*", "Bitta aniq *maqsad*", "Одна ясная *цель*"),
    ("statement", "bridge", "Someone builds the *bridge*", "Kimdir *koʻprik* quradi", "Кто-то строит *мост*"),
    ("statement", "chat", "First, *listen*", "Avval *tinglang*", "Сначала *слушайте*"),
    ("title", "city", "How a *city* grows", "*Shahar* qanday oʻsadi", "Как растёт *город*"),
    ("statement", "hourglass", "Time *runs*", "Vaqt *oʻtyapti*", "Время *идёт*"),
]


def look(line):
    key, en, uz, ru, seen_en, seen_uz, seen_ru, colours, parts, best, brief = [x.strip() for x in line.split("|")]
    bg, ink, accent, second = colours.split()
    back, move, layout, font, plate, mark, *flags = parts.split()
    display, weight, text = FONTS[font]
    assert contrast(ink, bg) >= 7 and contrast(accent, bg) >= 4.5, f"{key}: {contrast(ink, bg):.1f}, {contrast(accent, bg):.1f}"
    out = {"id": key, "group": "own", "title": {"en": en, "uz": uz, "ru": ru}, "detail": {"en": seen_en, "uz": seen_uz, "ru": seen_ru},
           "bg": bg, "ink": ink, "accent": accent, "accent2": second, "sheet": mix(bg, "#ffffff", 0.1 if light(bg) < 0.18 else 0.72),
           "backdrop": back, "motion": move, "layout": layout, "display": display, "weight": weight, "text": text or display, "brief": brief, "best": best}
    out |= {k: v for k, v in [("plate", plate), ("mark", mark)] if v not in ("none", "-")}
    for flag in flags:
        name, _, value = flag.partition("=")
        out[name] = float(value) if value else True
    return out


def main():
    own = [look(line) for line in LOOKS.strip().splitlines()]
    styles = FILM / "styles.json"
    others = [s for s in json.loads(styles.read_text()) if s["group"] != "own"]
    assert not {s["id"] for s in own} & {s["id"] for s in others}
    styles.write_text(json.dumps(own + others, ensure_ascii=False, separators=(",", ":")))
    samples = json.loads((FILM / "samples.json").read_text())
    samples["own"] = [{"kind": kind, "act": act, "title": {"en": en, "uz": uz, "ru": ru}} for kind, act, en, uz, ru in SAMPLES]
    (FILM / "samples.json").write_text(json.dumps(samples, ensure_ascii=False, separators=(",", ":")))
    print(len(own), "own looks,", len(own) + len(others), "in all")


if __name__ == "__main__":
    main()
