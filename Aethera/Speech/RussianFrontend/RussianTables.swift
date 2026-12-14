// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/tables.py (nouns, numeral stress, derived tables).
import Foundation

/// A noun that agrees with numerals: gender (m/f/n, p = plural only), animate, the six singular and six plural
/// forms (nom…prep) and the form after 2–4 (два час+а vs до ч+аса).
struct RuNoun: Sendable {
    let gender: String
    let animate: Bool
    let singular: [String]
    let plural: [String]
    let few: String
}

/// Lookup tables of the normaliser (tables.py).
enum RuTables {
    static let upper = "А-ЯЁ"
    static let letter = "а-яёА-ЯЁ"
    static let vowels = "аеёиоуыэюяАЕЁИОУЫЭЮЯ"
    static let punctuationClass = RuClean.punctuationClass
    static let numberPattern = #"\d+(?:,\d+)?"#

    static func plainWord(_ word: String) -> String { RuText.lower(RuText.replace(word, "+", "")) }

    // Nouns agreeing with numerals: gender (m/f/n, p = plural only, suffix a = animate) + 12 stressed forms
    // (sg/pl nom..prep) + an optional 13th form after 2-4 (два час+а vs до ч+аса).
    static let nounsText = """
    р+убль m р+убль рубл+я рубл+ю р+убль рублём рубл+е рубл+и рубл+ей рубл+ям рубл+и рубл+ями рубл+ях
    коп+ейка f коп+ейка коп+ейки коп+ейке коп+ейку коп+ейкой коп+ейке коп+ейки коп+еек коп+ейкам коп+ейки коп+ейками коп+ейках
    +евро m +евро +евро +евро +евро +евро +евро +евро +евро +евро +евро +евро +евро
    ю+ань m ю+ань ю+аня ю+аню ю+ань ю+анем ю+ане ю+ани ю+аней ю+аням ю+ани ю+анями ю+анях
    гр+ивна f гр+ивна гр+ивны гр+ивне гр+ивну гр+ивной гр+ивне гр+ивны гр+ивен гр+ивнам гр+ивны гр+ивнами гр+ивнах
    г+од m г+од г+ода г+оду г+од г+одом год+у г+оды л+ет год+ам г+оды год+ами год+ах
    ч+ас m ч+ас ч+аса ч+асу ч+ас ч+асом ч+асе час+ы час+ов час+ам час+ы час+ами час+ах час+а
    мин+ута f мин+ута мин+уты мин+уте мин+уту мин+утой мин+уте мин+уты мин+ут мин+утам мин+уты мин+утами мин+утах
    сек+унда f сек+унда сек+унды сек+унде сек+унду сек+ундой сек+унде сек+унды сек+унд сек+ундам сек+унды сек+ундами сек+ундах
    миллисек+унда f миллисек+унда миллисек+унды миллисек+унде миллисек+унду миллисек+ундой миллисек+унде миллисек+унды миллисек+унд миллисек+ундам миллисек+унды миллисек+ундами миллисек+ундах
    д+ень m д+ень дн+я дн+ю д+ень днём дн+е дн+и дн+ей дн+ям дн+и дн+ями дн+ях
    нед+еля f нед+еля нед+ели нед+еле нед+елю нед+елей нед+еле нед+ели нед+ель нед+елям нед+ели нед+елями нед+елях
    м+иля f м+иля м+или м+иле м+илю м+илей м+иле м+или м+иль м+илям м+или м+илями м+илях
    м+есяц m м+есяц м+есяца м+есяцу м+есяц м+есяцем м+есяце м+есяцы м+есяцев м+есяцам м+есяцы м+есяцами м+есяцах
    с+утки p с+утки с+уток с+уткам с+утки с+утками с+утках с+утки с+уток с+уткам с+утки с+утками с+утках
    в+ек m в+ек в+ека в+еку в+ек в+еком в+еке век+а век+ов век+ам век+а век+ами век+ах
    т+онна f т+онна т+онны т+онне т+онну т+онной т+онне т+онны т+онн т+оннам т+онны т+оннами т+оннах
    шт+ука f шт+ука шт+уки шт+уке шт+уку шт+укой шт+уке шт+уки шт+ук шт+укам шт+уки шт+уками шт+уках
    р+аз m р+аз р+аза р+азу р+аз р+азом р+азе раз+ы р+аз раз+ам раз+ы раз+ами раз+ах
    челов+ек ma челов+ек челов+ека челов+еку челов+ека челов+еком челов+еке л+юди челов+ек челов+екам люд+ей людьм+и л+юдях
    ребёнок ma ребёнок ребёнка ребёнку ребёнка ребёнком ребёнке д+ети дет+ей д+етям дет+ей детьм+и д+етях
    м+есто n м+есто м+еста м+есту м+есто м+естом м+есте мест+а м+ест мест+ам мест+а мест+ами мест+ах
    числ+о n числ+о числ+а числ+у числ+о числ+ом числ+е ч+исла ч+исел ч+ислам ч+исла ч+ислами ч+ислах
    стро+ение n стро+ение стро+ения стро+ению стро+ение стро+ением стро+ении стро+ения стро+ений стро+ениям стро+ения стро+ениями стро+ениях
    эт+аж m эт+аж этаж+а этаж+у эт+аж этаж+ом этаж+е этаж+и этаж+ей этаж+ам этаж+и этаж+ами этаж+ах
    д+ом m д+ом д+ома д+ому д+ом д+омом д+оме дом+а дом+ов дом+ам дом+а дом+ами дом+ах
    т+ом m т+ом т+ома т+ому т+ом т+омом т+оме том+а том+ов том+ам том+а том+ами том+ах
    н+омер m н+омер н+омера н+омеру н+омер н+омером н+омере номер+а номер+ов номер+ам номер+а номер+ами номер+ах
    к+орпус m к+орпус к+орпуса к+орпусу к+орпус к+орпусом к+орпусе корпус+а корпус+ов корпус+ам корпус+а корпус+ами корпус+ах
    г+ород m г+ород г+орода г+ороду г+ород г+ородом г+ороде город+а город+ов город+ам город+а город+ами город+ах
    посёлок m посёлок посёлка посёлку посёлок посёлком посёлке посёлки посёлков посёлкам посёлки посёлками посёлках
    пере+улок m пере+улок пере+улка пере+улку пере+улок пере+улком пере+улке пере+улки пере+улков пере+улкам пере+улки пере+улками пере+улках
    рис+унок m рис+унок рис+унка рис+унку рис+унок рис+унком рис+унке рис+унки рис+унков рис+ункам рис+унки рис+унками рис+унках
    ур+ок m ур+ок ур+ока ур+оку ур+ок ур+оком ур+оке ур+оки ур+оков ур+окам ур+оки ур+оками ур+оках
    т+ысяча f т+ысяча т+ысячи т+ысяче т+ысячу т+ысячей т+ысяче т+ысячи т+ысяч т+ысячам т+ысячи т+ысячами т+ысячах
    глав+а f глав+а глав+ы глав+е глав+у глав+ой глав+е гл+авы гл+ав гл+авам гл+авы гл+авами гл+авах
    стран+ица f стран+ица стран+ицы стран+ице стран+ицу стран+ицей стран+ице стран+ицы стран+иц стран+ицам стран+ицы стран+ицами стран+ицах
    +улица f +улица +улицы +улице +улицу +улицей +улице +улицы +улиц +улицам +улицы +улицами +улицах
    кварт+ира f кварт+ира кварт+иры кварт+ире кварт+иру кварт+ирой кварт+ире кварт+иры кварт+ир кварт+ирам кварт+иры кварт+ирами кварт+ирах
    шк+ола f шк+ола шк+олы шк+оле шк+олу шк+олой шк+оле шк+олы шк+ол шк+олам шк+олы шк+олами шк+олах
    табл+ица f табл+ица табл+ицы табл+ице табл+ицу табл+ицей табл+ице табл+ицы табл+иц табл+ицам табл+ицы табл+ицами табл+ицах
    стать+я f стать+я стать+и стать+е стать+ю статьёй стать+е стать+и стат+ей стать+ям стать+и стать+ями стать+ях
    ч+асть f ч+асть ч+асти ч+асти ч+асть ч+астью ч+асти ч+асти част+ей част+ям ч+асти част+ями част+ях
    пл+ощадь f пл+ощадь пл+ощади пл+ощади пл+ощадь пл+ощадью пл+ощади пл+ощади площад+ей площад+ям пл+ощади площад+ями площад+ях
    +область f +область +области +области +область +областью +области +области област+ей област+ям +области област+ями област+ях
    дер+евня f дер+евня дер+евни дер+евне дер+евню дер+евней дер+евне дер+евни дерев+ень деревн+ям дер+евни деревн+ями деревн+ях
    с+ерия f с+ерия с+ерии с+ерии с+ерию с+ерией с+ерии с+ерии с+ерий с+ериям с+ерии с+ериями с+ериях
    д+оллар m
    ц+ент m
    п+енс m
    ф+унт m
    проц+ент m
    килом+етр m
    м+етр m
    сантим+етр m
    миллим+етр m
    л+итр m
    миллил+итр m
    килогр+амм m
    гр+амм m
    миллигр+амм m
    гр+адус m
    гект+ар m
    п+ункт m
    б+алл m
    кл+асс m
    рай+он m
    просп+ект m
    сез+он m
    эт+ап m
    разд+ел m
    милли+он m
    милли+ард m
    трилли+он m
    б+айт m б+айт
    килоб+айт m килоб+айт
    мегаб+айт m мегаб+айт
    гигаб+айт m гигаб+айт
    тераб+айт m тераб+айт
    мегаб+ит m мегаб+ит
    гигаб+ит m гигаб+ит
    в+атт m в+атт
    килов+атт m килов+атт
    в+ольт m в+ольт
    амп+ер m амп+ер
    г+ерц m г+ерц
    килог+ерц m килог+ерц
    мегаг+ерц m мегаг+ерц
    гигаг+ерц m гигаг+ерц
    дециб+ел m дециб+ел
    """
    static let adjectives: [(String, String)] = [
        ("квадратный", "квадр+атный квадр+атного квадр+атному квадр+атный квадр+атным квадр+атном квадр+атные квадр+атных квадр+атным квадр+атные квадр+атными квадр+атных"),
        ("кубический", "куб+ический куб+ического куб+ическому куб+ический куб+ическим куб+ическом куб+ические куб+ических куб+ическим куб+ические куб+ическими куб+ических"),
    ]

    /// `_parse_nouns()`: lemma -> entry, in the order of the text (Python dict order; FORMS depends on it).
    static let stressedNouns: (order: [String], table: [String: RuNoun]) = {
        var order: [String] = [], table: [String: RuNoun] = [:]
        func put(_ key: String, _ noun: RuNoun) {
            if table[key] == nil { order.append(key) }
            table[key] = noun
        }
        for line in RuText.split(Py.strip(nounsText), "\n") {
            let fields = RuText.splitWhitespace(line)
            let lemma = fields[0], kind = fields[1]
            var forms = Array(fields.dropFirst(2))
            if forms.count < 12 {
                let many = forms.first ?? lemma + "ов"
                forms = ["", "а", "у", "", "ом", "е"].map { lemma + $0 } + [lemma + "ы", many]
                    + ["ам", "ы", "ами", "ах"].map { lemma + $0 }
            }
            put(plainWord(lemma), RuNoun(gender: RuText.string(kind.unicodeScalars.prefix(1)),
                                         animate: RuText.hasSuffix(kind, "a"),
                                         singular: Array(forms[0..<6]), plural: Array(forms[6..<12]),
                                         few: forms.count > 12 ? forms[12] : forms[1]))
        }
        for (adjective, adjForms) in adjectives {
            let adj = RuText.splitWhitespace(adjForms)
            for lemma in ["метр", "километр", "сантиметр"] {
                let base = table[lemma]!
                put("\(adjective) \(lemma)", RuNoun(
                    gender: base.gender, animate: base.animate,
                    singular: zip(adj[0..<6], base.singular).map { "\($0) \($1)" },
                    plural: zip(adj[6...], base.plural).map { "\($0) \($1)" },
                    few: "\(adj[7]) \(base.singular[1])"))
            }
        }
        return (order, table)
    }()

    /// STRESSED: forms with "+" marks.
    static var stressed: [String: RuNoun] { stressedNouns.table }

    /// NOUNS: the same forms without marks.
    static let nouns: [String: RuNoun] = stressedNouns.table.mapValues { n in
        RuNoun(gender: n.gender, animate: n.animate, singular: n.singular.map(plainWord),
               plural: n.plural.map(plainWord), few: plainWord(n.few))
    }

    /// FORMS: every plain form -> the first lemma that has it.
    static let forms: [String: String] = {
        var forms: [String: String] = [:]
        for lemma in stressedNouns.order {
            let n = nouns[lemma]!
            for form in n.singular + n.plural where forms[form] == nil { forms[form] = lemma }
        }
        return forms
    }()

    /// Numeral forms whose homograph or rare stress is marked explicitly (`_numeral_stress`).
    static let numeralStress: [String: String] = {
        var table: [String: String] = ["один": "од+ин", "сорок": "с+орок", "сорока": "сорок+а", "пятой": "п+ятой"]
        for n in [5, 6, 7, 8, 9, 10, 20, 30] {   // пять+ю
            let word = (try? RuNumbers.cardinal(n, "ins")) ?? ""
            table[word] = RuNumbers.dropLast(word, 1) + "+ю"
        }
        for n in [50, 60, 70, 80] {   // пять+юдесятью
            let word = (try? RuNumbers.cardinal(n, "ins")) ?? ""
            table[word] = word.replacingFirst("ю", with: "+ю")
        }
        for h in 2..<10 {   // двухс+от, пятист+ам
            for (c, tail) in [("gen", "с+от"), ("dat", "ст+ам"), ("ins", "ст+ами"), ("prep", "ст+ах")] {
                let unit = (try? RuNumbers.cardinal(h, c)) ?? ""
                table[unit + RuText.replace(tail, "+", "")] = unit + tail
            }
        }
        for c in RuNumbers.cases {   // тридц+атое
            for (gender, plural) in [("m", false), ("f", false), ("n", false), ("m", true)] {
                for animate in [false, true] {
                    let word = (try? RuNumbers.ordinal(30, c, gender, plural, animate)) ?? ""
                    table[word] = RuText.replace(word, "тридцат", "тридц+ат")
                }
            }
        }
        return table
    }()

    static let units: [String: (lemma: String, tail: String)] = Dictionary(
        uniqueKeysWithValues: unitList.map { ($0.0, (lemma: $0.1, tail: $0.2)) })
    static let scaleTable: [String: String] = Dictionary(uniqueKeysWithValues: scales)
}
