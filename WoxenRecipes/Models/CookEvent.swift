import Foundation
import SwiftData

/// Én registrering af, at en ret er blevet lavet. Grundlaget for historik og forslag.
@Model
final class CookEvent {
    @Attribute(.unique) var id: UUID
    var date: Date
    var recipe: Recipe?
    var modifiedAt: Date

    init(id: UUID = UUID(), date: Date = .now) {
        self.id = id
        self.date = date
        self.modifiedAt = .now
    }
}
