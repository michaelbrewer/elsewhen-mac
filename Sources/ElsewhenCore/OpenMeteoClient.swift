import Foundation

public struct GeocodedPlace: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let region: String?
    public let country: String?
    public let zoneID: String
    public let lat: Double
    public let lon: Double
    public let population: Int

    public init(
        name: String,
        region: String?,
        country: String?,
        zoneID: String,
        lat: Double,
        lon: Double,
        population: Int = 0
    ) {
        self.id = "\(name)|\(region ?? "")|\(country ?? "")|\(zoneID)|\(lat),\(lon)"
        self.name = name
        self.region = region
        self.country = country
        self.zoneID = zoneID
        self.lat = lat
        self.lon = lon
        self.population = population
    }

    public var subtitle: String {
        [region, country]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != name }
            .joined(separator: ", ")
    }
}

public enum OpenMeteoClient {
    private struct GeocodeResponse: Decodable {
        let results: [GeocodeItem]?
    }

    private struct GeocodeItem: Decodable {
        let name: String?
        let admin1: String?
        let country: String?
        let timezone: String?
        let latitude: Double?
        let longitude: Double?
        let feature_code: String?
        let population: Int?
    }

    private struct ForecastItem: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double?
            let weather_code: Int?
        }
        struct Hourly: Decodable {
            let time: [Int64]?
            let temperature_2m: [Double?]?
            let weather_code: [Int?]?
        }
        let current: Current?
        let hourly: Hourly?
    }

    public static func geocodeURL(query: String, count: Int = 10) -> URL? {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "name", value: query)
        ]
        return components?.url
    }

    public static func forecastURL(coords: [GeoPoint]) -> URL? {
        guard !coords.isEmpty else { return nil }
        let lats = coords.map { String(format: "%.4f", $0.lat) }.joined(separator: ",")
        let lons = coords.map { String(format: "%.4f", $0.lon) }.joined(separator: ",")
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "past_days", value: "2"),
            URLQueryItem(name: "forecast_days", value: "4"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "latitude", value: lats),
            URLQueryItem(name: "longitude", value: lons)
        ]
        return components?.url
    }

    public static func parseGeocodingJSON(_ data: Data) -> [GeocodedPlace] {
        guard let decoded = try? JSONDecoder().decode(GeocodeResponse.self, from: data),
              let items = decoded.results else {
            return []
        }
        let nonPlaceCodes: Set<String> = ["AIRF", "AIRP", "AIRB", "RSTN", "HSTS"]
        let valid = items.compactMap { item -> (place: GeocodedPlace, isPopulated: Bool)? in
            guard let name = item.name, !name.isEmpty,
                  let tz = item.timezone, !tz.isEmpty,
                  TimeZone(identifier: tz) != nil,
                  let lat = item.latitude,
                  let lon = item.longitude else {
                return nil
            }
            let code = item.feature_code ?? ""
            let isPopulated = !nonPlaceCodes.contains(code)
            return (
                GeocodedPlace(
                    name: name,
                    region: item.admin1,
                    country: item.country,
                    zoneID: tz,
                    lat: lat,
                    lon: lon,
                    population: item.population ?? 0
                ),
                isPopulated
            )
        }
        let populated = valid.filter(\.isPopulated).map(\.place)
        return populated.isEmpty ? valid.map(\.place) : populated
    }

    /// Open-Meteo returns a single JSON object for 1 coordinate and an array for multiple.
    public static func parseForecastJSON(
        _ data: Data,
        keys: [String],
        coords: [GeoPoint],
        now: Date = Date()
    ) -> [String: WeatherReading] {
        let items: [ForecastItem]
        if let arr = try? JSONDecoder().decode([ForecastItem].self, from: data) {
            items = arr
        } else if let single = try? JSONDecoder().decode(ForecastItem.self, from: data) {
            items = [single]
        } else {
            return [:]
        }

        var out: [String: WeatherReading] = [:]
        for i in 0..<min(keys.count, items.count, coords.count) {
            guard let temp = items[i].current?.temperature_2m else { continue }
            var hourlyPoints: [HourlyWeatherPoint] = []
            if let h = items[i].hourly,
               let times = h.time,
               let temps = h.temperature_2m {
                let codes = h.weather_code ?? []
                let n = min(times.count, temps.count)
                hourlyPoints.reserveCapacity(n)
                for j in 0..<n {
                    guard let hTemp = temps[j] else { continue }
                    let code = j < codes.count ? codes[j] : nil
                    hourlyPoints.append(HourlyWeatherPoint(
                        unixTime: times[j],
                        celsius: (hTemp * 10.0).rounded() / 10.0,
                        weatherCode: code
                    ))
                }
            }
            out[keys[i]] = WeatherReading(
                celsius: (temp * 10.0).rounded() / 10.0,
                weatherCode: items[i].current?.weather_code,
                fetchedAt: now,
                lat: coords[i].lat,
                lon: coords[i].lon,
                hourly: hourlyPoints
            )
        }
        return out
    }

    public static func searchPlaces(query: String, session: URLSession = .shared) async -> [GeocodedPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let url = geocodeURL(query: trimmed) else { return [] }
        do {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.cachePolicy = .returnCacheDataElseLoad
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return parseGeocodingJSON(data)
        } catch {
            return []
        }
    }

    public static func fetchWeather(
        entries: [(key: String, coord: GeoPoint)],
        session: URLSession = .shared
    ) async -> [String: WeatherReading] {
        guard !entries.isEmpty,
              let url = forecastURL(coords: entries.map(\.coord)) else {
            return [:]
        }
        do {
            let request = URLRequest(url: url, timeoutInterval: 10)
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
            return parseForecastJSON(
                data,
                keys: entries.map(\.key),
                coords: entries.map(\.coord),
                now: Date()
            )
        } catch {
            return [:]
        }
    }
}
