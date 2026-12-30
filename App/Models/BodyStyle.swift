import Foundation

/// The silhouette used for the 3D car. Each one has its own blueprint.
enum BodyStyle: String, Codable, CaseIterable, Identifiable {
    case coupe, sedan, suv, truck, hatch, wagon, supercar, muscle, roadster, van

    var id: String { rawValue }

    var label: String {
        switch self {
        case .coupe: return "Coupe"
        case .sedan: return "Sedan"
        case .suv: return "SUV"
        case .truck: return "Truck"
        case .hatch: return "Hatch"
        case .wagon: return "Wagon"
        case .supercar: return "Supercar"
        case .muscle: return "Muscle"
        case .roadster: return "Convertible"
        case .van: return "Van"
        }
    }
}
