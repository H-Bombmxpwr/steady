import SwiftUI

/// A day to show on the Day Plan, and where on it to land.
///
/// The day plan is the one place a day is laid out, so a day, a meal or a
/// workout tapped anywhere else in the app goes through here to get to it.
struct DayRequest: Equatable {
    enum Focus: Equatable {
        /// `TrainingSession.skipKey`
        case session(String)
        case meal(Meal)
    }

    let id = UUID()
    let date: Date
    var focus: Focus?
}

extension EnvironmentValues {
    @Entry var openDay: (DayRequest) -> Void = { _ in }
}
