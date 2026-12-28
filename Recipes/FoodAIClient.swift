import Foundation

// MARK: - Asking the AI

/// One question for the AI, with everything that bounds it.
struct FoodAIRequest: Sendable {
    var prompt: String
    var grounded = false
    var temperature = 0.4
    /// Someone is watching a spinner, so quick models go first.
    var interactive = true
    /// A JSON Schema the reply has to fit, when the model supports one.
    var schema: Data?
    /// When the whole job this belongs to runs out of time.
    var deadline: Deadline?
}

/// The seam between Steady and Gemini: a stub in tests, the shared
/// transport in the app.
protocol FoodAIClient: Sendable {
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply
    func generate(_ request: FoodAIRequest) async throws -> AIFoodEstimator.RawReply
}

extension FoodAIClient {
    func generate(_ request: FoodAIRequest) async throws -> AIFoodEstimator.RawReply {
        try await generate(request.prompt, grounded: request.grounded, temperature: request.temperature, interactive: request.interactive)
    }
}

struct GeminiFoodAI: FoodAIClient {
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        try await AIFoodEstimator.rawGenerate(prompt: prompt, grounded: grounded, temperature: temperature,
                                              interactive: interactive, preferFullModel: !interactive)
    }

    func generate(_ request: FoodAIRequest) async throws -> AIFoodEstimator.RawReply {
        try await AIFoodEstimator.rawGenerate(prompt: request.prompt, grounded: request.grounded, temperature: request.temperature,
                                              interactive: request.interactive, preferFullModel: !request.interactive,
                                              schema: request.schema, deadline: request.deadline)
    }
}

enum FoodAIError: LocalizedError, Equatable {
    case unusable, notARecipe, nothingFits, tooSlow
    var errorDescription: String? {
        switch self {
        case .unusable: return "The AI sent back something unusable. Try again."
        case .notARecipe: return "Couldn't find a recipe there. For Instagram or TikTok, paste the caption or recipe text instead."
        case .nothingFits: return "No suitable food ideas came back. Try again, or choose a saved meal or recipe."
        case .tooSlow: return "The AI took too long, so this was stopped. Your choices are still here."
        }
    }
}

// MARK: - One time limit for a whole job

/// A moment everything in a job shares. Giving every attempt its own fresh
/// limit is how three tries at a minute each became a screen that looked
/// frozen.
struct Deadline: Sendable, Equatable {
    let date: Date
    /// Less than this and another request would only be cut off.
    static let worthAsking: TimeInterval = 8

    init(seconds: TimeInterval, from now: Date = Date()) { date = now.addingTimeInterval(seconds) }

    var remaining: TimeInterval { date.timeIntervalSinceNow }

    /// Runs `work` and gives up when the time is gone, cancelling it.
    func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let left = remaining
        guard left > 0 else { throw FoodAIError.tooSlow }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(left))
                throw FoodAIError.tooSlow
            }
            defer { group.cancelAll() }
            do {
                return try await group.next()!
            } catch {
                // Being cancelled from outside isn't running out of time.
                try Task.checkCancellation()
                throw error
            }
        }
    }
}

// MARK: - Lenient decoding of what the model sends

enum AIJSONLoose {
    /// Takes the JSON out of whatever surrounds it: a code fence, a sentence
    /// before it, a sign-off after.
    static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        guard let first = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let last = text.lastIndex(where: { $0 == "}" || $0 == "]" }), first < last else {
            throw FoodAIError.unusable
        }
        guard let value = try? JSONDecoder().decode(T.self, from: Data(text[first...last].utf8)) else {
            throw FoodAIError.unusable
        }
        return value
    }
}

/// One bad element costs only itself.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// A number sent as 2, 2.5, "2.5", "2 cups", "35g" or "1/2".
struct FlexibleNumber: Decodable {
    let value: Double?

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if let number = try? box.decode(Double.self) {
            value = number.isFinite ? number : nil
        } else if let text = try? box.decode(String.self) {
            value = RecipeAmount.number(in: text)
        } else {
            value = nil
        }
    }

    /// As a whole number. Nil when it's too big to be one, which would
    /// otherwise crash the conversion.
    var whole: Int? { value.flatMap { abs($0) < 1_000_000 ? Int($0) : nil } }

    /// Never negative: nothing on a plate is.
    var amount: Double? { value.flatMap { $0 >= 0 && $0 < 1_000_000 ? $0 : nil } }
}
