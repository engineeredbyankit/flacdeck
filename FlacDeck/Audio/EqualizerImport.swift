import Foundation

/// Reads equalizer settings other programs save:
/// - Poweramp's presets (.json, .pa-eq-preset), also several in one file
/// - AutoEq's headphone settings, which Equalizer APO reads too: ParametricEQ, FixedBandEQ
///   and GraphicEQ (.txt), and Room EQ Wizard's filters
/// - EasyEffects presets (.json)
/// - Rockbox presets (.cfg), in all three ways it has written them
/// - foobar2000 presets (.feq), 18 numbers
/// - ten numbers, the way people share them in forums
///
/// Settings made for FlacDeck's ten bands are taken as they are. For others the faders and knobs
/// are set so that their curve comes as close as they can. A setting with a kind of filter
/// FlacDeck doesn't know is refused: leaving the filter out would give a different sound.
nonisolated enum EqualizerImport {
    struct Found {
        var preset: EqualizerPreset
        /// How far the curve is from the original at most, in dB, between 40 Hz and 16 kHz.
        /// 0 when it was taken as it is.
        var error = 0.0
    }

    /// Why a setting wasn't taken, to go after its name.
    struct Refused: Error {
        let reason: String

        static func unknown(_ filter: String) -> Refused {
            Refused(reason: "has a kind of filter FlacDeck doesn't know (\(filter.prefix(20)))")
        }
    }

    struct Result {
        var found: [Found] = []
        var refused: [(name: String, reason: String)] = []
    }

    static func read(_ url: URL) -> Result {
        guard let text = TextFile.read(url) else { return Result() }
        return read(text, name: name(of: url))
    }

    /// "Sennheiser HD 650 ParametricEQ.txt" → "Sennheiser HD 650"
    static func name(of url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        for ending in ["ParametricEQ", "FixedBandEQ", "GraphicEQ"] where name.lowercased().hasSuffix(ending.lowercased()) {
            name = String(name.dropLast(ending.count))
        }
        name = name.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-_")))
        return name.isEmpty ? "Imported" : name
    }

    static func read(_ text: String, name: String) -> Result {
        if let json = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed), !(json is NSNumber) {
            var result = Result()
            fromJSON(json, name: name, into: &result)
            return result
        }
        return read(name) { try graphic(text) ?? filters(text) ?? rockbox(text) ?? numbers(text) }
    }

    private static func read(_ name: String, _ sound: () throws -> Sound?) -> Result {
        do {
            guard let sound = try sound() else { return Result() }
            return Result(found: [Found(preset: EqualizerPreset(name: name, bands: sound.bands, bass: sound.bass, treble: sound.treble), error: sound.error)])
        } catch {
            return Result(refused: [(name, (error as? Refused)?.reason ?? error.localizedDescription)])
        }
    }

    // MARK: What's in a file

    private struct Filter {
        let kind: Biquad.Kind
        let frequency: Double
        let gain: Double
        /// 0 when the file doesn't say.
        let q: Double

        init?(_ kind: Biquad.Kind, _ frequency: Double?, _ gain: Double?, _ q: Double?) {
            guard let frequency, let gain, (10...24_000).contains(frequency), gain.isFinite, abs(gain) <= 60 else { return nil }
            self.kind = kind
            self.frequency = frequency
            self.gain = gain
            self.q = q.map { $0.isFinite && $0 > 0 ? min(max($0, 0.1), 30) : 0 } ?? 0
        }
    }

    private struct Sound {
        var bands = EqualizerSettings.flat
        var bass = 0.0
        var treble = 0.0
        var error = 0.0
    }

    private static func fromJSON(_ json: Any, name: String, into result: inout Result) {
        if let list = json as? [Any] {
            for item in list { fromJSON(item, name: name, into: &result) }
            return
        }
        guard let object = json as? [String: Any] else { return }
        let title = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let own = title.isEmpty ? name : String(title.prefix(60))
        let one = read(own) {
            if let bands = object["bands"] as? [[String: Any]] { return try poweramp(bands) }
            return try easyEffects(object)
        }
        result.found += one.found
        result.refused += one.refused
    }

    /// Poweramp's first two are its bass and treble knobs (at 90 Hz and 10 kHz), then the bands.
    /// The numbers for the kinds of filter are from files it saved; it has no list of them.
    private static func poweramp(_ bands: [[String: Any]]) throws -> Sound? {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        var bass = 0.0
        var treble = 0.0
        var filters: [Filter] = []
        for (index, band) in bands.enumerated() where number(band["gain"]) != 0 {
            guard number(band["channels"]) ?? 0 == 0 else {
                throw Refused(reason: "has bands for one ear only, and FlacDeck's are always for both")
            }
            let type = number(band["type"]) ?? 2
            guard let kind: Biquad.Kind = type == 0 ? .lowShelf : type == 1 ? .highShelf : type == 2 ? .band : nil else {
                throw Refused.unknown("type \(type.formatted())")
            }
            guard let filter = Filter(kind, number(band["frequency"]), number(band["gain"]), number(band["q"])) else {
                throw Refused(reason: "has a band with numbers that make no sense")
            }
            if index == 0, kind == .lowShelf {
                bass = filter.gain
            } else if index == 1, kind == .highShelf {
                treble = filter.gain
            } else {
                filters.append(filter)
            }
        }
        guard !bands.isEmpty else { return nil }
        guard bass != 0 || treble != 0 else { return sound(from: filters) }
        var sound = sound(from: filters, usesKnobs: false)
        sound.bass = rounded(bass)
        sound.treble = rounded(treble)
        return sound
    }

    /// The equalizer of an EasyEffects (or PulseEffects) preset, wherever it is in the file.
    private static func easyEffects(_ object: [String: Any], depth: Int = 0) throws -> Sound? {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        if object["band0"] is [String: Any] {
            let filters = try object.keys.filter { $0.hasPrefix("band") }.compactMap { key -> Filter? in
                guard let band = object[key] as? [String: Any], band["mute"] as? Bool != true else { return nil }
                let type = band["type"] as? String ?? "Bell"
                let kind: Biquad.Kind
                switch type.lowercased() {
                case "bell": kind = .band
                case "lo-shelf": kind = .lowShelf
                case "hi-shelf": kind = .highShelf
                case "off": return nil
                default: throw Refused.unknown(type)
                }
                return Filter(kind, number(band["frequency"]), number(band["gain"]), number(band["q"]))
            }
            return filters.isEmpty ? nil : sound(from: filters)
        }
        guard depth < 6 else { return nil }
        for key in object.keys.sorted() {
            if let inner = object[key] as? [String: Any], let found = try easyEffects(inner, depth: depth + 1) { return found }
        }
        return nil
    }

    /// "Filter 1: ON PK Fc 105 Hz Gain 6.4 dB Q 0.70", one per line. Ones that are OFF don't count.
    private static func filters(_ text: String) throws -> Sound? {
        let kinds: [String: Biquad.Kind] = ["PK": .band, "PEQ": .band, "LS": .lowShelf, "LSC": .lowShelf, "HS": .highShelf, "HSC": .highShelf]
        let filters = try text.components(separatedBy: .newlines).compactMap { line -> Filter? in
            let words = line.split(whereSeparator: \.isWhitespace).map { $0.uppercased() }
            guard let on = words.firstIndex(of: "ON"), words.first?.hasPrefix("FILTER") == true, on + 1 < words.count, words[on + 1] != "NONE" else { return nil }
            guard let kind = kinds[words[on + 1]] else { throw Refused.unknown(words[on + 1]) }
            func after(_ word: String) -> Double? {
                words.firstIndex(of: word).flatMap { $0 + 1 < words.count ? Double(words[$0 + 1].replacingOccurrences(of: ",", with: ".")) : nil }
            }
            guard let filter = Filter(kind, after("FC"), after("GAIN"), after("Q")) else {
                throw Refused(reason: "has a filter with numbers that make no sense")
            }
            return filter
        }
        return filters.isEmpty ? nil : sound(from: filters)
    }

    /// "GraphicEQ: 20 -0.2; 21 -0.2; …": points of the curve itself.
    private static func graphic(_ text: String) -> Sound? {
        guard let line = text.components(separatedBy: .newlines).first(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("graphiceq:") }),
              let colon = line.firstIndex(of: ":") else { return nil }
        let points = line[line.index(after: colon)...].split(separator: ";").compactMap { part -> (x: Double, gain: Double)? in
            let pair = part.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            guard pair.count == 2, pair[0] > 0, pair[0].isFinite, pair[1].isFinite, abs(pair[1]) <= 100 else { return nil }
            return (log2(pair[0]), pair[1])
        }.sorted { $0.x < $1.x }
        guard points.count > 1 else { return nil }
        // Straight lines between the points, and level outside them.
        return fit(points)
    }

    /// A curve given as points: its frequencies (as powers of 2, in order) and gains.
    private static func fit(_ points: [(x: Double, gain: Double)]) -> Sound? {
        let curve = frequencies.map { frequency -> Double in
            let x = log2(frequency)
            guard let next = points.firstIndex(where: { $0.x >= x }) else { return points[points.count - 1].gain }
            guard next > 0, points[next].x > points[next - 1].x else { return points[next].gain }
            let (a, b) = (points[next - 1], points[next])
            return a.gain + (b.gain - a.gain) * (x - a.x) / (b.x - a.x)
        }
        // These files are turned down as a whole so nothing clips. FlacDeck does that by itself,
        // so any level will do: the one the bands can follow best, in steps of 1, then 0.25 dB.
        func best(_ levels: [Double]) -> (level: Double, sound: Sound)? {
            levels.map { level in (level, fit(curve.map { $0 - level })) }.min { $0.1.error < $1.1.error }
        }
        let range = max(curve.min()!, -40)...max(min(curve.max()!, 40), max(curve.min()!, -40))
        guard let rough = best(Array(stride(from: range.lowerBound, through: range.upperBound, by: 1))) else { return nil }
        return best(stride(from: -0.75, through: 0.75, by: 0.25).map { rough.level + $0 })?.sound
    }

    /// Rockbox's settings, in tenths: a q of 7 is 0.7 and a gain of 35 is 3.5 dB. It has written
    /// them in three ways (its settings_list.c reads the last two):
    ///
    ///     eq band 0 cutoff: 60        one line for each of cutoff, q and gain. The first of the
    ///                                 five is a low shelf and the last a high one.
    ///     eq low shelf filter: 60, 7, 35
    ///     eq filter 0: 60, 7, 35, LOW_SHELF
    private static func rockbox(_ text: String) throws -> Sound? {
        var filters: [Filter] = []
        var old: [Int: [String: Double]] = [:]
        for line in text.components(separatedBy: .newlines) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            let values = line[line.index(after: colon)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard name.first == "eq", name.count > 2 else { continue }
            if name.count == 4, name[1] == "band", let band = Int(name[2]), let value = values.first.flatMap({ Double($0) }) {
                old[band, default: [:]][name[3]] = value
                continue
            }
            let kind: Biquad.Kind
            switch name[1] {
            case "low" where name[2] == "shelf": kind = .lowShelf
            case "high" where name[2] == "shelf": kind = .highShelf
            case "peak": kind = .band
            case "filter":
                guard values.count > 3 else { continue }
                switch values[3].uppercased() {
                case "LOW_SHELF": kind = .lowShelf
                case "PEAK": kind = .band
                case "HIGH_SHELF": kind = .highShelf
                default: throw Refused.unknown(values[3])
                }
            default: continue
            }
            guard values.count > 2, let filter = tenths(kind, Double(values[0]), Double(values[1]), Double(values[2])) else { continue }
            filters.append(filter)
        }
        if filters.isEmpty, let last = old.keys.max(), last > 0 {
            for (band, values) in old {
                let kind: Biquad.Kind = band == 0 ? .lowShelf : band == last ? .highShelf : .band
                if let filter = tenths(kind, values["cutoff"], values["q"], values["gain"]) { filters.append(filter) }
            }
        }
        return filters.isEmpty ? nil : sound(from: filters)
    }

    private static func tenths(_ kind: Biquad.Kind, _ cutoff: Double?, _ q: Double?, _ gain: Double?) -> Filter? {
        Filter(kind, cutoff, gain.map { $0 / 10 }, q.map { $0 / 10 })
    }

    /// Nothing but ten numbers, or a foobar2000 preset: a number on each of the first 18 lines,
    /// and anything after that.
    private static func numbers(_ text: String) -> Sound? {
        let words = text.split { $0.isWhitespace || ",;|/".contains($0) }
        let values = words.compactMap { Double($0) }
        if words.count == EqualizerSettings.flat.count, values.count == words.count, values.allSatisfy(EqualizerSettings.range.contains) {
            return Sound(bands: values)
        }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.filter { !$0.isWhitespace } }.filter { !$0.isEmpty }
        let gains = lines.prefix(foobarBands.count).compactMap { Double($0) }
        guard gains.count == foobarBands.count, gains.allSatisfy({ abs($0) <= 20 }) else { return nil }
        return fit(zip(foobarBands, gains).map { (log2($0), $1) })
    }

    /// The middle of each of foobar2000's bands, half an octave apart.
    private static let foobarBands: [Double] = [55, 77, 110, 156, 220, 311, 440, 622, 880, 1245, 1760, 2489, 3520, 4978, 7040, 9956, 14_080, 19_912]

    // MARK: Fitting

    private static let rate = 48_000.0
    /// 12 points an octave, 20 Hz to 20 kHz.
    private static let frequencies = (0...120).map { 20 * pow(1000, Double($0) / 120) }

    private static func rounded(_ gain: Double) -> Double {
        let range = EqualizerSettings.range
        // + 0 so there's no -0.
        return min(max((gain * 10).rounded() / 10, range.lowerBound), range.upperBound) + 0
    }

    private static func sound(from filters: [Filter], usesKnobs: Bool = true) -> Sound {
        // The same bands as FlacDeck's, an octave wide: nothing to work out.
        var bands = EqualizerSettings.flat
        var isSame = true
        var used = Set<Int>()
        for filter in filters {
            guard filter.kind == .band, filter.q == 0 || (1.2...1.6).contains(filter.q),
                  let index = EqualizerSettings.frequencies.firstIndex(where: { abs(filter.frequency / $0 - 1) < 0.04 }),
                  used.insert(index).inserted, EqualizerSettings.range.contains(filter.gain) else {
                isSame = false
                break
            }
            bands[index] = rounded(filter.gain)
        }
        if isSame { return Sound(bands: bands) }
        let shapes = filters.map { filter in
            Biquad(filter.kind, frequency: filter.frequency, sampleRate: rate, q: filter.q == 0 ? nil : filter.q).with(decibels: filter.gain)
        }
        // A shelf is what the bass and treble knobs do, so those help to follow one.
        return fit(frequencies.map { frequency in shapes.reduce(0) { $0 + $1.decibels(at: frequency, sampleRate: rate) } },
                   bass: usesKnobs && filters.contains { $0.kind == .lowShelf && $0.gain != 0 },
                   treble: usesKnobs && filters.contains { $0.kind == .highShelf && $0.gain != 0 })
    }

    /// The gains whose curve is closest to `target` (least squares, a few rounds because a
    /// filter's shape changes a little with its gain): the ten bands, and the knobs if asked.
    private static func fit(_ target: [Double], bass: Bool = false, treble: Bool = false) -> Sound {
        let used = EqualizerSettings.filters.filter { $0.kind == .band || ($0.kind == .lowShelf ? bass : treble) }
        let count = used.count
        let shapes = used.map { Biquad($0.kind, frequency: $0.frequency, sampleRate: rate) }
        var gains = [Double](repeating: 0, count: count)
        func curve(_ filter: Int, _ gain: Double) -> [Double] {
            let shape = shapes[filter].with(decibels: gain)
            return frequencies.map { shape.decibels(at: $0, sampleRate: rate) }
        }
        for _ in 0..<12 {
            var left = target
            var slopes: [[Double]] = []
            for filter in 0..<count {
                let now = curve(filter, gains[filter])
                let more = curve(filter, gains[filter] + 0.5)
                slopes.append(zip(more, now).map { ($0 - $1) * 2 })
                for index in left.indices { left[index] -= now[index] }
            }
            // The normal equations, with a little weight on small changes so it stays calm.
            var matrix = (0..<count).map { row in
                (0..<count).map { column in
                    zip(slopes[row], slopes[column]).reduce(row == column ? 0.05 : 0) { $0 + $1.0 * $1.1 }
                } + [zip(slopes[row], left).reduce(0) { $0 + $1.0 * $1.1 }]
            }
            for row in 0..<count {
                let pivot = (row..<count).max { abs(matrix[$0][row]) < abs(matrix[$1][row]) } ?? row
                matrix.swapAt(row, pivot)
                guard abs(matrix[row][row]) > 1e-9 else { continue }
                for other in 0..<count where other != row {
                    let factor = matrix[other][row] / matrix[row][row]
                    for column in row...count { matrix[other][column] -= factor * matrix[row][column] }
                }
            }
            for filter in 0..<count where abs(matrix[filter][filter]) > 1e-9 {
                gains[filter] = min(max(gains[filter] + matrix[filter][count] / matrix[filter][filter], EqualizerSettings.range.lowerBound), EqualizerSettings.range.upperBound)
            }
        }
        gains = gains.map(rounded)
        let result = gains.indices.map { curve($0, gains[$0]) }
        let error = frequencies.indices.filter { (40...16_000).contains(frequencies[$0]) }
            .map { index in abs(target[index] - result.reduce(0) { $0 + $1[index] }) }.max() ?? 0
        var sound = Sound(bands: Array(gains.prefix(EqualizerSettings.flat.count)), error: error)
        for (filter, gain) in zip(used, gains) {
            if filter.kind == .lowShelf { sound.bass = gain }
            if filter.kind == .highShelf { sound.treble = gain }
        }
        return sound
    }
}
