import Foundation

/// A scanned code to a food: yours first, then Open Food Facts, then USDA.
enum BarcodeLookup {
    static func find(_ code: String) async throws -> FoodItem? {
        if let mine = remembered(code) { return mine }
        let codes = forms(of: code)
        var trouble: Error?
        do {
            if let item = try await OpenFoodFacts.lookup(barcode: codes.first ?? code) { return item }
        } catch { trouble = error }
        if let item = await FoodDataCentral.lookup(barcodes: codes) { return item }
        // Only "not found" if somebody actually answered.
        if let trouble { throw trouble }
        return nil
    }

    /// The same product number at each length it's written in. USDA lists some
    /// with 12 digits and some padded to 14, and matches only the exact form.
    static func forms(of code: String) -> [String] {
        guard !code.isEmpty, code.allSatisfy(\.isNumber) else { return [code] }
        let full = expandedUPCE(code) ?? code
        let bare = String(full.drop { $0 == "0" })
        guard !bare.isEmpty else { return [code] }
        var out = [full]
        for length in [12, 13, 14] where bare.count <= length {
            out.append(String(repeating: "0", count: length - bare.count) + bare)
        }
        out.append(bare)
        return out.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Small packages carry a squeezed 8-digit UPC-E; databases list the full
    /// 12 digits. Nil when it isn't one (EAN-8 is 8 digits too: the check
    /// digit tells them apart).
    static func expandedUPCE(_ code: String) -> String? {
        let d = code.compactMap(\.wholeNumberValue)
        guard d.count == 8, d[0] <= 1 else { return nil }
        let middle: [Int] = switch d[6] {
        case 0, 1, 2: [d[1], d[2], d[6], 0, 0, 0, 0, d[3], d[4], d[5]]
        case 3: [d[1], d[2], d[3], 0, 0, 0, 0, 0, d[4], d[5]]
        case 4: [d[1], d[2], d[3], d[4], 0, 0, 0, 0, 0, d[5]]
        default: [d[1], d[2], d[3], d[4], d[5], 0, 0, 0, 0, d[6]]
        }
        let upca = [d[0]] + middle
        let sum = upca.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) }
        guard (10 - sum % 10) % 10 == d[7] else { return nil }
        return (upca + [d[7]]).map(String.init).joined()
    }

    // MARK: Yours

    /// What you entered for a code nobody knew, so scanning it again works.
    private static let key = "food.barcodes"

    /// Without leading zeros, which scanners add and drop.
    private static func name(_ code: String) -> String { forms(of: code).min { $0.count < $1.count } ?? code }

    static func remember(_ item: FoodItem, for code: String) {
        var all = load()
        all[name(code)] = item
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func remembered(_ code: String) -> FoodItem? { load()[name(code)] }

    private static func load() -> [String: FoodItem] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: FoodItem].self, from: $0) } ?? [:]
    }
}
