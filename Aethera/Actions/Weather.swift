import AppKit
import CoreLocation

/// Where the user is (asked once, cached 30 min). Falls back to Tashkent — the owner's city — when denied.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()
    static let tashkent = CLLocation(latitude: 41.31, longitude: 69.28)
    /// Last known city (English) — used in every answer's context without prompting again.
    private(set) var lastCity: String?
    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var cached: (location: CLLocation, at: Date)?
    private var cityCache: [String: String] = [:]

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isAllowed: Bool { status == .authorizedAlways }

    /// Settings/onboarding "Allow location" button: prompt, then resolve the city once.
    func requestAccess() {
        Task {
            if let loc = await location() { _ = await cityName(for: loc, language: .english) }
        }
    }

    /// "Now: Thursday, 12 November 2026, 23:04 · Tashkent" — prepended to every question, so answers never assume
    /// the wrong time of day or place (it said "Good morning" at 23:04 and assumed London).
    func contextLine(now: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        // The 2B read "01:32" as 1:32 PM; the part of day in words fixes that (and "Good morning" at night).
        let hour = Calendar.current.component(.hour, from: now)
        let part = hour < 5 ? "night" : hour < 12 ? "morning" : hour < 17 ? "afternoon" : hour < 22 ? "evening" : "night"
        // Where the user is, and how we know — it answered "I don't know" to "what is my current location?".
        let place = lastCity.map { "\($0) (from Location Services)" }
            ?? (isAllowed ? "Tashkent, Uzbekistan (Location Services on, city not resolved yet)"
                          : "probably Tashkent, Uzbekistan (location access is off)")
        return "Now: \(f.string(from: now)) (\(part)) · User's location: \(place)"
    }

    func location() async -> CLLocation? {
        if let c = cached, Date.now.timeIntervalSince(c.at) < 1800 { return c.location }
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        let result: CLLocation? = await withCheckedContinuation { c in
            waiters.append(c)
            if manager.authorizationStatus == .authorizedAlways { manager.requestLocation() }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                self?.finish(nil)
            }
        }
        if let result { cached = (result, .now) }
        return result
    }

    /// "Tashkent" / "Ташкент" for the reply (Apple geocoder; cached per rounded position).
    func cityName(for loc: CLLocation, language: SpokenLanguage) async -> String? {
        let key = String(format: "%.1f,%.1f,%@", loc.coordinate.latitude, loc.coordinate.longitude, language.rawValue)
        if let c = cityCache[key] { return c }
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(
            loc, preferredLocale: Locale(identifier: language == .russian ? "ru_RU" : "en_GB"))
        let name = placemarks?.first?.locality
        if let name { cityCache[key] = name }
        if language == .english, let name { lastCity = name }
        return name
    }

    private func finish(_ loc: CLLocation?) {
        let w = waiters
        waiters = []
        w.forEach { $0.resume(returning: loc) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let loc = locations.last
        Task { @MainActor in self.finish(loc) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            switch self.manager.authorizationStatus {
            case .authorizedAlways: if !self.waiters.isEmpty { self.manager.requestLocation() }
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }
}

/// Real weather from Open-Meteo (free, no key). Only a rounded position (~1 km) leaves the Mac.
enum WeatherService {
    struct Day: Sendable { let max: Double; let min: Double; let code: Int; let rainChance: Int }
    struct Report: Sendable { let currentTemp: Double; let currentCode: Int; let days: [Day] }

    static func fetch(_ loc: CLLocation) async throws -> Report {
        let lat = String(format: "%.2f", loc.coordinate.latitude)
        let lon = String(format: "%.2f", loc.coordinate.longitude)
        let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)"
            + "&current=temperature_2m,weather_code"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            + "&timezone=auto&forecast_days=3")!
        var req = URLRequest(url: url)
        req.timeoutInterval = 4
        let (data, _) = try await URLSession.shared.data(for: req)
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Report {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cur = o["current"] as? [String: Any], let daily = o["daily"] as? [String: Any],
              let t = (cur["temperature_2m"] as? NSNumber)?.doubleValue,
              let c = (cur["weather_code"] as? NSNumber)?.intValue,
              let maxs = daily["temperature_2m_max"] as? [NSNumber], let mins = daily["temperature_2m_min"] as? [NSNumber],
              let codes = daily["weather_code"] as? [NSNumber]
        else { throw URLError(.cannotParseResponse) }
        let rain = (daily["precipitation_probability_max"] as? [NSNumber?]) ?? []
        let days = (0..<min(maxs.count, mins.count, codes.count)).map { i in
            Day(max: maxs[i].doubleValue, min: mins[i].doubleValue, code: codes[i].intValue,
                rainChance: (i < rain.count ? rain[i]?.intValue : nil) ?? 0)
        }
        return Report(currentTemp: t, currentCode: c, days: days)
    }

    /// WMO weather code → a few words.
    static func describe(_ code: Int, _ l: SpokenLanguage) -> String {
        let ru = l == .russian
        switch code {
        case 0: return ru ? "ясно" : "clear"
        case 1, 2: return ru ? "переменная облачность" : "partly cloudy"
        case 3: return ru ? "облачно" : "cloudy"
        case 45, 48: return ru ? "туман" : "foggy"
        case 51...57: return ru ? "морось" : "drizzle"
        case 61...67: return ru ? "дождь" : "rain"
        case 71...77: return ru ? "снег" : "snow"
        case 80...82: return ru ? "ливни" : "showers"
        case 85, 86: return ru ? "снегопад" : "snow showers"
        case 95...99: return ru ? "гроза" : "thunderstorms"
        default: return ru ? "переменно" : "mixed"
        }
    }

    /// One short sentence. `day` 0 = now/today, 1 = tomorrow, 2 = the day after.
    static func sentence(_ r: Report, day: Int, city: String, _ l: SpokenLanguage) -> String {
        let deg = { (v: Double) in String(Int(v.rounded())) }
        if day == 0 {
            let today = r.days.first
            let range = today.map { l == .russian ? ", днём до \(deg($0.max))" : ", up to \(deg($0.max)) today" } ?? ""
            return l == .russian
                ? "В \(city) сейчас \(deg(r.currentTemp))°, \(describe(r.currentCode, l))\(range)."
                : "\(city): \(deg(r.currentTemp))°, \(describe(r.currentCode, l))\(range)."
        }
        guard r.days.indices.contains(day) else { return l == .russian ? "Не знаю." : "I don't know." }
        let d = r.days[day]
        let when = day == 1 ? (l == .russian ? "Завтра" : "Tomorrow") : (l == .russian ? "Послезавтра" : "The day after")
        let rain = d.rainChance >= 30 ? (l == .russian ? ", дождь \(d.rainChance)%" : ", rain \(d.rainChance)%") : ""
        return l == .russian
            ? "\(when) в \(city) от \(deg(d.min)) до \(deg(d.max))°, \(describe(d.code, l))\(rain)."
            : "\(when) in \(city): \(deg(d.min)) to \(deg(d.max))°, \(describe(d.code, l))\(rain)."
    }

    @MainActor
    static func openWeatherApp() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
