import UIKit
import Vision

/// Reads a Nutrition Facts panel from a photo, on the phone. No network and no
/// AI, so it works when the food databases and Gemini don't.
enum NutritionLabelReader {
    struct Label: Equatable {
        var calories: Int
        var protein: Double?
        var grams: Double?
        /// The numbers are per 100 g, as on European labels, not per serving.
        var per100g = false
        var facts = NutritionFacts()

        /// Calories the macros add up to. Far from the printed figure means
        /// something was misread.
        var looksOff: Bool {
            guard let protein else { return true }
            let sum = protein * 4 + facts.carbsGrams * 4 + facts.fatGrams * 9
            return abs(sum - Double(calories)) > max(30, Double(calories) * 0.3)
        }
    }

    struct Piece {
        var text: String
        /// Vision's box: 0…1, from the bottom left.
        var box: CGRect
    }

    static func read(_ image: UIImage) async -> Label? {
        guard let cg = image.cgImage else { return nil }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
            let pieces = (request.results ?? []).compactMap { r in
                r.topCandidates(1).first.map { Piece(text: $0.string, box: r.boundingBox) }
            }
            return parse(rows(pieces))
        }.value
    }

    /// Text on the same printed line, left to right, top line first. A label's
    /// name, amount and percent come back as separate pieces.
    static func rows(_ pieces: [Piece]) -> [String] {
        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            // Against the row's last piece, so a slightly tilted photo still lines up.
            if let i = rows.indices.last, let near = rows[i].last,
               abs(near.box.midY - piece.box.midY) < min(near.box.height, piece.box.height) * 0.5 {
                rows[i].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }

    static func parse(_ rows: [String]) -> Label? {
        let lines = rows.map(clean)
        guard let calories = calories(in: lines), calories > 0 else { return nil }
        var label = Label(calories: calories)

        func grams(_ names: String...) -> Double? {
            for name in names { if let v = amount(name, unit: "g", in: lines) { return v } }
            return nil
        }
        func mg(_ name: String) -> Double? { amount(name, unit: "mg", in: lines) }

        label.protein = grams("protein")
        var f = NutritionFacts()
        f.carbsGrams = grams("total carbohydrate", "total carb", "carbohydrate", "carbs") ?? 0
        f.fatGrams = grams("total fat", "^fat") ?? 0
        f.saturatedFatGrams = grams("saturated fat", "sat fat", "saturates", "saturated") ?? 0
        f.transFatGrams = grams("trans fat") ?? 0
        f.fiberGrams = grams("dietary fiber", "fiber", "fibre") ?? 0
        f.sugarGrams = grams("total sugars", "^sugars", "of which sugars", "sugars") ?? 0
        // "Includes 10g Added Sugars": the only amount printed before its name.
        f.addedSugarGrams = first(#"includes? (\d+(?:\.\d+)?) ?g? ?added"#, in: lines) ?? 0
        f.cholesterolMg = mg("cholesterol") ?? 0
        // European labels give salt in grams; sodium is 40% of it.
        f.sodiumMg = mg("sodium") ?? grams("^salt").map { $0 * 400 } ?? 0
        f.potassiumMg = mg("potassium") ?? 0
        f.calciumMg = mg("calcium") ?? 0
        f.ironMg = mg("iron") ?? 0
        label.facts = f

        // A label with neither is a photo of something else that said "calories".
        guard label.protein != nil || f.carbsGrams > 0 || f.fatGrams > 0 else { return nil }

        if let i = lines.firstIndex(where: { $0.contains("serving size") || $0.contains("serv size") }) {
            // The size is sometimes on the next line.
            label.grams = FoodMeasure.grams(inServingSize: lines[i])
                ?? (i + 1 < lines.count ? FoodMeasure.grams(inServingSize: lines[i + 1]) : nil)
        } else if lines.contains(where: { $0.contains("per 100") }) {
            label.per100g = true
            label.grams = 100
        }
        return label
    }

    /// Lowercased, with what the camera reliably gets wrong put right.
    private static func clean(_ row: String) -> String {
        var s = row.lowercased().replacingOccurrences(of: ",", with: ".")
        for (pattern, fix) in [
            (#"\bless than (\d)"#, "$1"),
            (#"<\s*(?=\d)"#, ""),
            (#"\b[o0]\s*(m?g)\b"#, "0$1"),   // "Og"
            (#"(?<=\d)o(?=\d|\s*m?g\b)"#, "0"),  // "1Og"
            (#"\b[li](?=\d*\s*m?g\b)"#, "1"), // "l6g"
            (#"(\d)\s+(m?g)\b"#, "$1$2")
        ] {
            s = s.replacingOccurrences(of: pattern, with: fix, options: .regularExpression)
        }
        return s
    }

    private static func calories(in lines: [String]) -> Int? {
        // European: "1046 kj / 250 kcal". The kcal figure, never the kJ.
        if let kcal = first(#"(\d+(?:\.\d+)?) ?kcal"#, in: lines) { return Int(kcal.rounded()) }
        for (i, line) in lines.enumerated() {
            guard let word = line.range(of: "calories"), !line.contains("calories from"),
                  !line.contains("calories a day"), !line.contains("calorie diet") else { continue }
            if let n = number(#"(\d{1,4})"#, in: String(line[word.upperBound...])) { return Int(n) }
            // The figure is set much larger, so it can land on a line of its own.
            for j in [i + 1, i - 1] where lines.indices.contains(j) {
                if let n = number(#"^\s*(\d{1,4})\s*$"#, in: lines[j]) { return Int(n) }
            }
        }
        return nil
    }

    /// The first amount after `name`. With two columns (per serving and per
    /// container) that's the serving. A leading "^" ties it to the line's start.
    private static func amount(_ name: String, unit: String, in lines: [String]) -> Double? {
        let anchored = name.hasPrefix("^")
        let word = anchored ? String(name.dropFirst()) : name
        for line in lines {
            guard let found = line.range(of: word), !anchored || line.hasPrefix(word) else { continue }
            let rest = String(line[found.upperBound...])
            if let n = number("(\\d+(?:\\.\\d+)?)\(unit)\\b", in: rest) { return n }
            // "8g" is often read as "89". With no unit anywhere and a 9 on
            // the end of two or more digits, that's what happened.
            if unit == "g", rest.range(of: #"\dm?g\b"#, options: .regularExpression) == nil,
               let n = number(#"^[^\d]*(\d+(?:\.\d+)?)9(?![\d%.])"#, in: rest) { return n }
        }
        return nil
    }

    private static func first(_ pattern: String, in lines: [String]) -> Double? {
        lines.lazy.compactMap { number(pattern, in: $0) }.first
    }

    private static func number(_ pattern: String, in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return Double(text[r])
    }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        self = switch o {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
