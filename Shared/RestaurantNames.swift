import Foundation

/// One restaurant, however its name is written: "Chick-fil-A", "chick fil a",
/// "Chick Fil-A Restaurant".
enum RestaurantNames {
    /// Two names are the same place when their keys match.
    static func key(_ name: String) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: #"['’‘`´®™.]"#, with: "", options: .regularExpression)
        var words = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.count > 1, words.first == "the" { words.removeFirst() }
        let joined = words.joined()
        if let known = aliases[joined] { return known }
        while words.count > 1, let last = words.last, generic.contains(last) { words.removeLast() }
        let short = words.joined()
        return aliases[short] ?? short
    }

    /// The name as it's usually written, when it's a chain Steady knows.
    static func knownChain(_ name: String) -> String? { chainsByKey[key(name)] }

    /// Words a map or a sign adds to a name without changing whose it is.
    private static let generic: Set<String> = ["restaurant", "restaurants", "cafe", "coffee", "company", "co", "inc", "usa"]

    /// Joined words → key, for names that differ by more than punctuation.
    private static let aliases: [String: String] = [
        "chipotlemexicangrill": "chipotle",
        "kentuckyfriedchicken": "kfc",
        "dunkindonuts": "dunkin",
        "qdobamexicaneats": "qdoba", "qdobamexicangrill": "qdoba",
        "cavagrill": "cava",
        "mcds": "mcdonalds", "mcdonald": "mcdonalds",
        "wendy": "wendys",
        "popeyeslouisianakitchen": "popeyes",
        "sonicdrivein": "sonic",
        "fiveguysburgersandfries": "fiveguys",
        "jackinthebox": "jackinthebox", "jitb": "jackinthebox",
        "raisingcaneschickenfingers": "raisingcanes", "canes": "raisingcanes",
        "moessouthwestgrill": "moes",
        "jerseymikessubs": "jerseymikes",
        "jimmyjohnssandwiches": "jimmyjohns", "jimmyjohnsgourmetsandwiches": "jimmyjohns",
        "firehousesubs": "firehouse", "firehouse": "firehouse",
        "ihoprestaurant": "ihop", "internationalhouseofpancakes": "ihop",
        "panera": "panerabread",
        "noodlesandco": "noodles", "noodlesandcompany": "noodles",
        "pandaexpresschinesekitchen": "pandaexpress",
        "dominospizza": "dominos",
        "papajohnspizza": "papajohns",
        "tacojohnsinternational": "tacojohns",
        "deltacomexicangrill": "deltaco",
        "culversbutterburgers": "culvers",
        "zaxbyschickenfingersandbuffalowings": "zaxbys",
        "krispykremedoughnuts": "krispykreme",
        "applebeesgrillandbar": "applebees", "applebeesneighborhoodgrillandbar": "applebees",
        "chilisgrillandbar": "chilis",
        "bww": "buffalowildwings", "cpk": "californiapizzakitchen", "dq": "dairyqueen", "outback": "outbacksteakhouse",
        "innoutburger": "innout", "churchschicken": "churchstexaschicken", "einsteinbros": "einsteinbrosbagels",
        "redrobingourmetburgersandbrews": "redrobin", "redrobingourmetburgers": "redrobin",
        "elpolloloco": "elpolloloco", "pfchangs": "pfchangs", "pfchangschinabistro": "pfchangs"
    ]

    /// Offered as taps, biggest first. Anything else can be typed.
    static let commonChains = [
        "Chipotle", "Chick-fil-A", "McDonald's", "Subway", "Starbucks", "Panera Bread", "Taco Bell", "Wendy's",
        "CAVA", "Sweetgreen", "Panda Express", "Jersey Mike's", "Burger King", "Dunkin'", "Popeyes", "KFC",
        "Domino's", "Pizza Hut", "Five Guys", "Raising Cane's", "Qdoba", "Jimmy John's", "Sonic", "Arby's",
        "Culver's", "Whataburger", "Wingstop", "Shake Shack", "In-N-Out Burger", "Jack in the Box", "Firehouse Subs",
        "Noodles & Company", "Zaxby's", "Del Taco", "El Pollo Loco", "Olive Garden", "Texas Roadhouse", "Applebee's",
        "Chili's", "Cracker Barrel", "Denny's", "IHOP", "Red Lobster", "Red Robin", "P.F. Chang's", "Dairy Queen",
        "Bojangles", "Carl's Jr.", "Hardee's", "Little Caesars", "Papa Johns", "Long John Silver's", "Moe's Southwest Grill",
        "Potbelly", "Tropical Smoothie Cafe", "First Watch", "Krispy Kreme", "Auntie Anne's", "White Castle", "Taco John's"
    ]

    private static let chainsByKey = Dictionary(commonChains.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })

    /// "a burrito bowl" + Chipotle → "a burrito bowl from Chipotle".
    static func adding(_ name: String, to text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "\(name) " }
        return text.localizedCaseInsensitiveContains(name) ? text : "\(text) from \(name)"
    }
}

extension Restaurant {
    /// A place as it was typed or found. A chain Steady knows drops its
    /// branch: the menu, and the news about it, is the same everywhere.
    static func named(_ name: String, address: String = "", area: String = "") -> Restaurant? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !RestaurantNames.key(name).isEmpty else { return nil }
        if let chain = RestaurantNames.knownChain(name) { return Restaurant(name: chain) }
        let area = area.trimmingCharacters(in: .whitespacesAndNewlines)
        return Restaurant(name: name, address: address, area: area, isChain: address.isEmpty && area.isEmpty)
    }

    /// Whether news about `chain` is news about this place.
    func isSame(chain: String) -> Bool { isChain && RestaurantNames.key(name) == RestaurantNames.key(chain) }

    /// Already in the list, however it's spelled.
    func isSame(as other: Restaurant) -> Bool {
        RestaurantNames.key(name) == RestaurantNames.key(other.name)
            && address.caseInsensitiveCompare(other.address) == .orderedSame && area.caseInsensitiveCompare(other.area) == .orderedSame
    }
}

extension DiscoverPreferences {
    /// False when it's already there.
    @discardableResult
    mutating func add(_ place: Restaurant) -> Bool {
        guard !restaurants.contains(where: { $0.isSame(as: place) }) else { return false }
        restaurants.append(place)
        return true
    }

    /// Puts an edited place where the old one was, and never leaves two alike.
    mutating func replace(_ id: Restaurant.ID, with place: Restaurant) {
        guard let index = restaurants.firstIndex(where: { $0.id == id }) else { return }
        restaurants[index] = place
        restaurants = restaurants.enumerated().filter { i, other in i == index || !other.isSame(as: place) }.map(\.element)
    }

    mutating func remove(_ id: Restaurant.ID) { restaurants.removeAll { $0.id == id } }

    mutating func setMuted(_ muted: Bool, _ id: Restaurant.ID) {
        for i in restaurants.indices where restaurants[i].id == id { restaurants[i].isMuted = muted }
    }
}
