import Foundation

/// One row of the built-in table. Figures are factory claims or widely reported tests, rounded.
struct CatalogCar: Identifiable, Hashable {
    let make: String
    let model: String
    let trim: String?
    let years: ClosedRange<Int>
    let spec: CarSpec
    let tier: PriceTier
    let aliases: [String]

    var id: String { "\(make)|\(model)|\(trim ?? "")|\(years.lowerBound)" }
    var name: String { [make, model, trim].compactMap { $0 }.joined(separator: " ") }
    var chassisSearch: String { ([make, model, trim ?? ""] + aliases).joined(separator: " ").lowercased() }
    func car(year: Int) -> Car {
        Car(year: year, make: make, model: model, trim: trim, spec: spec, source: .catalog, tier: tier)
    }
}

enum CarCatalog {
    private static func c(_ make: String, _ model: String, _ trim: String?, _ years: ClosedRange<Int>, _ body: BodyStyle, _ hp: Int, _ tq: Int, _ s: Double, _ lb: Int, _ drive: Drivetrain, _ engine: String, _ ind: Induction, _ redline: Int, _ tier: PriceTier = .sport, _ aliases: [String] = []) -> CatalogCar {
        CatalogCar(make: make, model: model, trim: trim, years: years,
                   spec: CarSpec(hp: hp, torque: tq, zeroToSixty: s, weight: lb, drive: drive, engine: engine, induction: ind, redline: redline, body: body),
                   tier: tier, aliases: aliases)
    }

    static let all: [CatalogCar] = [
        // BMW
        c("BMW", "M5", "Competition", 2018...2024, .sedan, 617, 553, 3.1, 4370, .awd, "4.4L twin-turbo V8", .turbo, 7200, .premium, ["f90", "s63"]),
        c("BMW", "M5", nil, 2025...2026, .sedan, 717, 738, 3.4, 5390, .awd, "4.4L twin-turbo V8 hybrid", .turbo, 7200, .premium, ["g90"]),
        c("BMW", "M5", nil, 2013...2016, .sedan, 560, 500, 4.0, 4380, .rwd, "4.4L twin-turbo V8", .turbo, 7200, .premium, ["f10", "s63"]),
        c("BMW", "M3", "Competition", 2021...2026, .sedan, 503, 479, 3.8, 3890, .rwd, "3.0L twin-turbo I6", .turbo, 7200, .premium, ["g80", "s58"]),
        c("BMW", "M3", nil, 2015...2018, .sedan, 425, 406, 3.9, 3540, .rwd, "3.0L twin-turbo I6", .turbo, 7600, .premium, ["f80", "s55"]),
        c("BMW", "M3", nil, 2008...2013, .coupe, 414, 295, 4.3, 3700, .rwd, "4.0L V8", .na, 8400, .premium, ["e92", "e90", "s65"]),
        c("BMW", "M3", nil, 2001...2006, .coupe, 333, 262, 4.8, 3415, .rwd, "3.2L I6", .na, 8000, .sport, ["e46", "s54"]),
        c("BMW", "M4", "Competition", 2021...2026, .coupe, 503, 479, 3.8, 3880, .rwd, "3.0L twin-turbo I6", .turbo, 7200, .premium, ["g82", "s58"]),
        c("BMW", "M4", nil, 2015...2020, .coupe, 425, 406, 3.9, 3530, .rwd, "3.0L twin-turbo I6", .turbo, 7600, .premium, ["f82", "s55"]),
        c("BMW", "M2", nil, 2023...2026, .coupe, 453, 406, 3.9, 3800, .rwd, "3.0L twin-turbo I6", .turbo, 7200, .premium, ["g87"]),
        c("BMW", "M2", "Competition", 2019...2021, .coupe, 405, 406, 4.2, 3600, .rwd, "3.0L twin-turbo I6", .turbo, 7600, .premium, ["f87"]),
        c("BMW", "M340i", nil, 2020...2026, .sedan, 382, 369, 4.1, 3880, .rwd, "3.0L turbo I6", .turbo, 7000, .sport, ["g20", "b58"]),
        c("BMW", "340i", nil, 2016...2019, .sedan, 320, 330, 4.6, 3580, .rwd, "3.0L turbo I6", .turbo, 7000, .sport, ["f30", "b58"]),
        c("BMW", "330i", nil, 2019...2026, .sedan, 255, 295, 5.6, 3620, .rwd, "2.0L turbo I4", .turbo, 6500, .sport, ["g20", "b48"]),
        c("BMW", "X5", "M Competition", 2020...2026, .suv, 617, 553, 3.7, 5370, .awd, "4.4L twin-turbo V8", .turbo, 7200, .premium, ["f95"]),
        c("BMW", "X3", "M Competition", 2020...2024, .suv, 503, 442, 3.7, 4550, .awd, "3.0L twin-turbo I6", .turbo, 7200, .premium, ["f97"]),

        // Porsche
        c("Porsche", "911", "Carrera", 2020...2026, .coupe, 379, 331, 4.0, 3350, .rwd, "3.0L twin-turbo flat-6", .turbo, 7500, .premium, ["992"]),
        c("Porsche", "911", "Carrera S", 2020...2026, .coupe, 443, 390, 3.3, 3380, .rwd, "3.0L twin-turbo flat-6", .turbo, 7500, .premium, ["992"]),
        c("Porsche", "911", "Turbo S", 2021...2026, .coupe, 640, 590, 2.6, 3640, .awd, "3.7L twin-turbo flat-6", .turbo, 7200, .exotic, ["992"]),
        c("Porsche", "911", "Turbo S", 2014...2019, .coupe, 580, 553, 2.8, 3550, .awd, "3.8L twin-turbo flat-6", .turbo, 7200, .exotic, ["991"]),
        c("Porsche", "911", "GT3", 2022...2026, .coupe, 502, 346, 3.2, 3160, .rwd, "4.0L flat-6", .na, 9000, .exotic, ["992"]),
        c("Porsche", "911", "Carrera S", 2012...2019, .coupe, 400, 325, 4.1, 3120, .rwd, "3.8L flat-6", .na, 7800, .premium, ["991"]),
        c("Porsche", "911", "Carrera S", 2005...2012, .coupe, 355, 295, 4.5, 3200, .rwd, "3.8L flat-6", .na, 7500, .premium, ["997"]),
        c("Porsche", "718 Cayman", "GTS 4.0", 2020...2026, .coupe, 394, 309, 3.8, 3190, .rwd, "4.0L flat-6", .na, 7800, .premium, ["982"]),
        c("Porsche", "718 Cayman", nil, 2017...2026, .coupe, 300, 280, 4.9, 3030, .rwd, "2.0L turbo flat-4", .turbo, 7500, .premium, ["982"]),
        c("Porsche", "Taycan", "Turbo S", 2020...2026, .sedan, 938, 818, 2.3, 5120, .awd, "Dual-motor EV", .electric, 16000, .exotic),
        c("Porsche", "Macan", "GTS", 2020...2024, .suv, 434, 406, 4.3, 4400, .awd, "2.9L twin-turbo V6", .turbo, 6800, .premium),
        c("Porsche", "Cayenne", "Turbo GT", 2022...2026, .suv, 650, 626, 3.1, 4830, .awd, "4.0L twin-turbo V8", .turbo, 6800, .exotic),

        // Mercedes
        c("Mercedes-AMG", "C63", "S", 2015...2021, .sedan, 503, 516, 3.8, 3990, .rwd, "4.0L twin-turbo V8", .turbo, 7000, .premium, ["w205", "mercedes", "amg", "m177"]),
        c("Mercedes-AMG", "C63", nil, 2008...2014, .sedan, 451, 443, 4.3, 3860, .rwd, "6.2L V8", .na, 7200, .premium, ["w204", "mercedes", "amg", "m156"]),
        c("Mercedes-AMG", "E63", "S", 2018...2023, .sedan, 603, 627, 3.3, 4590, .awd, "4.0L twin-turbo V8", .turbo, 7000, .premium, ["w213", "mercedes", "amg"]),
        c("Mercedes-AMG", "CLA 45", nil, 2020...2026, .sedan, 382, 354, 4.0, 3700, .awd, "2.0L turbo I4", .turbo, 7200, .premium, ["mercedes", "amg", "m139"]),
        c("Mercedes-AMG", "G 63", nil, 2019...2026, .suv, 577, 627, 4.3, 5850, .awd, "4.0L twin-turbo V8", .turbo, 6500, .exotic, ["g wagon", "g-wagon", "mercedes", "amg"]),
        c("Mercedes-AMG", "GT", "R", 2018...2021, .coupe, 577, 516, 3.5, 3600, .rwd, "4.0L twin-turbo V8", .turbo, 7200, .exotic, ["mercedes", "amg"]),
        c("Mercedes-Benz", "C300", nil, 2015...2026, .sedan, 255, 273, 5.8, 3700, .rwd, "2.0L turbo I4", .turbo, 6500, .sport, ["mercedes"]),

        // Audi
        c("Audi", "RS3", nil, 2022...2026, .sedan, 401, 369, 3.6, 3650, .awd, "2.5L turbo I5", .turbo, 7000, .premium),
        c("Audi", "RS5", nil, 2018...2025, .coupe, 444, 442, 3.7, 3990, .awd, "2.9L twin-turbo V6", .turbo, 6700, .premium),
        c("Audi", "RS6 Avant", nil, 2020...2026, .wagon, 591, 590, 3.5, 4990, .awd, "4.0L twin-turbo V8", .turbo, 6800, .exotic),
        c("Audi", "RS7", nil, 2020...2026, .sedan, 591, 590, 3.5, 4900, .awd, "4.0L twin-turbo V8", .turbo, 6800, .exotic),
        c("Audi", "R8", "V10 Performance", 2019...2023, .supercar, 602, 413, 3.2, 3660, .awd, "5.2L V10", .na, 8700, .exotic),
        c("Audi", "S4", nil, 2018...2025, .sedan, 349, 369, 4.4, 3840, .awd, "3.0L turbo V6", .turbo, 6500, .sport, ["b9"]),
        c("Audi", "S3", nil, 2022...2026, .sedan, 306, 295, 4.5, 3450, .awd, "2.0L turbo I4", .turbo, 6800, .sport),
        c("Audi", "TT RS", nil, 2018...2023, .coupe, 394, 354, 3.6, 3310, .awd, "2.5L turbo I5", .turbo, 7000, .premium),

        // Toyota / Lexus
        c("Toyota", "GR Supra", "3.0", 2020...2026, .coupe, 382, 368, 3.9, 3400, .rwd, "3.0L turbo I6", .turbo, 6500, .sport, ["a90", "mk5", "b58", "supra"]),
        c("Toyota", "GR Supra", "2.0", 2021...2025, .coupe, 255, 295, 5.0, 3180, .rwd, "2.0L turbo I4", .turbo, 6500, .sport, ["a90", "mk5", "supra"]),
        c("Toyota", "Supra", "Turbo", 1993...1998, .coupe, 320, 315, 4.6, 3400, .rwd, "3.0L twin-turbo I6", .turbo, 6800, .sport, ["mk4", "a80", "2jz"]),
        c("Toyota", "GR86", nil, 2022...2026, .coupe, 228, 184, 6.1, 2840, .rwd, "2.4L flat-4", .na, 7500, .economy, ["zn8", "86"]),
        c("Toyota", "GR Corolla", nil, 2023...2026, .hatch, 300, 295, 4.9, 3250, .awd, "1.6L turbo I3", .turbo, 7000, .sport),
        c("Toyota", "Camry", "XSE V6", 2018...2024, .sedan, 301, 267, 5.8, 3570, .fwd, "3.5L V6", .na, 6600, .economy),
        c("Toyota", "Tacoma", "TRD Pro", 2024...2026, .truck, 326, 465, 7.0, 5600, .fourWD, "2.4L turbo I4 hybrid", .turbo, 6000, .sport),
        c("Toyota", "Tundra", "TRD Pro", 2022...2026, .truck, 437, 583, 5.7, 6000, .fourWD, "3.4L twin-turbo V6 hybrid", .turbo, 6000, .sport),
        c("Toyota", "4Runner", "TRD Pro", 2015...2024, .suv, 270, 278, 7.8, 4750, .fourWD, "4.0L V6", .na, 6000, .sport),
        c("Lexus", "IS 500", nil, 2022...2026, .sedan, 472, 395, 4.4, 3890, .rwd, "5.0L V8", .na, 7300, .premium),
        c("Lexus", "RC F", nil, 2015...2024, .coupe, 472, 395, 4.3, 3960, .rwd, "5.0L V8", .na, 7300, .premium),
        c("Lexus", "LC 500", nil, 2018...2026, .coupe, 471, 398, 4.4, 4280, .rwd, "5.0L V8", .na, 7300, .premium),
        c("Lexus", "IS 350", nil, 2014...2026, .sedan, 311, 280, 5.6, 3700, .rwd, "3.5L V6", .na, 6600, .sport),

        // Nissan / Infiniti
        c("Nissan", "GT-R", nil, 2017...2024, .coupe, 565, 467, 2.9, 3930, .awd, "3.8L twin-turbo V6", .turbo, 6800, .exotic, ["r35", "godzilla", "gtr"]),
        c("Nissan", "Skyline GT-R", "V-Spec", 1999...2002, .coupe, 280, 289, 4.9, 3440, .awd, "2.6L twin-turbo I6", .turbo, 8000, .premium, ["r34", "rb26", "gtr"]),
        c("Nissan", "Z", "Performance", 2023...2026, .coupe, 400, 350, 4.3, 3600, .rwd, "3.0L twin-turbo V6", .turbo, 6800, .sport, ["rz34", "400z"]),
        c("Nissan", "370Z", nil, 2009...2020, .coupe, 332, 270, 5.0, 3300, .rwd, "3.7L V6", .na, 7500, .economy, ["z34"]),
        c("Nissan", "350Z", nil, 2003...2008, .coupe, 306, 268, 5.2, 3350, .rwd, "3.5L V6", .na, 7500, .economy, ["z33"]),
        c("Nissan", "240SX", nil, 1995...1998, .coupe, 155, 160, 8.2, 2800, .rwd, "2.4L I4", .na, 6500, .economy, ["s14", "silvia"]),
        c("Infiniti", "Q50", "Red Sport 400", 2016...2024, .sedan, 400, 350, 4.5, 3900, .rwd, "3.0L twin-turbo V6", .turbo, 6400, .sport, ["vr30"]),

        // Honda / Acura
        c("Honda", "Civic Type R", nil, 2023...2026, .hatch, 315, 310, 5.0, 3190, .fwd, "2.0L turbo I4", .turbo, 7000, .sport, ["fl5", "ctr"]),
        c("Honda", "Civic Type R", nil, 2017...2021, .hatch, 306, 295, 5.0, 3120, .fwd, "2.0L turbo I4", .turbo, 7000, .sport, ["fk8", "ctr"]),
        c("Honda", "Civic Si", nil, 2022...2026, .sedan, 200, 192, 6.8, 2950, .fwd, "1.5L turbo I4", .turbo, 6500, .economy, ["fe1"]),
        c("Honda", "Civic", nil, 2022...2026, .sedan, 158, 138, 7.5, 2900, .fwd, "2.0L I4", .na, 6700, .economy),
        c("Honda", "S2000", nil, 2000...2009, .roadster, 240, 162, 5.5, 2850, .rwd, "2.0L I4", .na, 9000, .sport, ["ap1", "ap2", "f20c", "s2k"]),
        c("Honda", "Accord", "2.0T", 2018...2022, .sedan, 252, 273, 5.7, 3400, .fwd, "2.0L turbo I4", .turbo, 6500, .economy),
        c("Acura", "Integra", "Type S", 2024...2026, .hatch, 320, 310, 5.1, 3290, .fwd, "2.0L turbo I4", .turbo, 7000, .sport),
        c("Acura", "NSX", nil, 2017...2022, .supercar, 573, 476, 2.9, 3880, .awd, "3.5L twin-turbo V6 hybrid", .turbo, 7500, .exotic),
        c("Acura", "TLX", "Type S", 2021...2026, .sedan, 355, 354, 4.9, 4220, .awd, "3.0L turbo V6", .turbo, 6500, .sport),

        // Subaru / Mazda / Mitsubishi
        c("Subaru", "WRX", nil, 2022...2026, .sedan, 271, 258, 5.4, 3320, .awd, "2.4L turbo flat-4", .turbo, 6000, .economy, ["va", "vb"]),
        c("Subaru", "WRX STI", nil, 2015...2021, .sedan, 310, 290, 4.7, 3390, .awd, "2.5L turbo flat-4", .turbo, 6700, .sport, ["sti", "va", "ej25"]),
        c("Subaru", "BRZ", nil, 2022...2026, .coupe, 228, 184, 6.0, 2840, .rwd, "2.4L flat-4", .na, 7500, .economy, ["zd8"]),
        c("Mazda", "MX-5 Miata", nil, 2019...2026, .roadster, 181, 151, 5.7, 2340, .rwd, "2.0L I4", .na, 7500, .economy, ["nd", "miata"]),
        c("Mazda", "RX-7", nil, 1993...2002, .coupe, 276, 231, 5.0, 2800, .rwd, "1.3L twin-turbo rotary", .turbo, 8000, .sport, ["fd", "13b"]),
        c("Mazda", "Mazda3", "2.5 Turbo", 2021...2026, .hatch, 250, 320, 5.9, 3450, .awd, "2.5L turbo I4", .turbo, 6000, .economy),
        c("Mitsubishi", "Lancer Evolution", "X", 2008...2015, .sedan, 291, 300, 4.7, 3520, .awd, "2.0L turbo I4", .turbo, 7000, .sport, ["evo", "4b11t"]),
        c("Mitsubishi", "Lancer Evolution", "IX", 2006...2007, .sedan, 286, 289, 4.6, 3260, .awd, "2.0L turbo I4", .turbo, 7000, .sport, ["evo", "4g63"]),

        // Ford
        c("Ford", "Mustang", "GT", 2024...2026, .muscle, 486, 418, 4.2, 3830, .rwd, "5.0L V8", .na, 7500, .sport, ["s650", "coyote"]),
        c("Ford", "Mustang", "GT", 2018...2023, .muscle, 460, 420, 4.2, 3790, .rwd, "5.0L V8", .na, 7500, .sport, ["s550", "coyote"]),
        c("Ford", "Mustang", "Dark Horse", 2024...2026, .muscle, 500, 418, 3.9, 3990, .rwd, "5.0L V8", .na, 7500, .sport, ["s650", "coyote"]),
        c("Ford", "Mustang", "EcoBoost", 2015...2026, .muscle, 315, 350, 5.0, 3530, .rwd, "2.3L turbo I4", .turbo, 6500, .economy),
        c("Ford", "Mustang Shelby", "GT500", 2020...2022, .muscle, 760, 625, 3.5, 4170, .rwd, "5.2L supercharged V8", .supercharged, 7500, .premium, ["predator"]),
        c("Ford", "Mustang Shelby", "GT350", 2015...2020, .muscle, 526, 429, 4.1, 3760, .rwd, "5.2L flat-plane V8", .na, 8250, .premium, ["voodoo"]),
        c("Ford", "F-150", "Raptor", 2021...2026, .truck, 450, 510, 5.5, 5700, .fourWD, "3.5L twin-turbo V6", .turbo, 6000, .sport),
        c("Ford", "F-150", "Raptor R", 2023...2026, .truck, 720, 640, 3.6, 6100, .fourWD, "5.2L supercharged V8", .supercharged, 7000, .premium),
        c("Ford", "F-150", "5.0", 2021...2026, .truck, 400, 410, 5.9, 4700, .fourWD, "5.0L V8", .na, 6500, .economy),
        c("Ford", "Bronco", "Raptor", 2022...2026, .suv, 418, 440, 6.0, 5700, .fourWD, "3.0L twin-turbo V6", .turbo, 6000, .sport),
        c("Ford", "Focus RS", nil, 2016...2018, .hatch, 350, 350, 4.6, 3460, .awd, "2.3L turbo I4", .turbo, 6800, .sport),

        // Chevrolet / Cadillac / GMC
        c("Chevrolet", "Corvette", "Stingray", 2020...2026, .supercar, 495, 470, 2.9, 3530, .rwd, "6.2L V8", .na, 6600, .premium, ["c8", "lt2"]),
        c("Chevrolet", "Corvette", "Z06", 2023...2026, .supercar, 670, 460, 2.6, 3670, .rwd, "5.5L flat-plane V8", .na, 8600, .exotic, ["c8", "lt6"]),
        c("Chevrolet", "Corvette", "Z06", 2015...2019, .coupe, 650, 650, 3.0, 3520, .rwd, "6.2L supercharged V8", .supercharged, 6500, .premium, ["c7", "lt4"]),
        c("Chevrolet", "Corvette", "Stingray", 2014...2019, .coupe, 455, 460, 3.8, 3300, .rwd, "6.2L V8", .na, 6600, .sport, ["c7", "lt1"]),
        c("Chevrolet", "Camaro", "SS", 2016...2024, .muscle, 455, 455, 4.0, 3680, .rwd, "6.2L V8", .na, 6500, .sport, ["lt1", "gen6"]),
        c("Chevrolet", "Camaro", "ZL1", 2017...2024, .muscle, 650, 650, 3.5, 3880, .rwd, "6.2L supercharged V8", .supercharged, 6500, .premium, ["lt4"]),
        c("Chevrolet", "Silverado", "1500 6.2", 2019...2026, .truck, 420, 460, 5.5, 5300, .fourWD, "6.2L V8", .na, 6000, .economy),
        c("Chevrolet", "Tahoe", "RST", 2021...2026, .suv, 420, 460, 5.7, 5700, .rwd, "6.2L V8", .na, 6000, .sport),
        c("Cadillac", "CT5-V", "Blackwing", 2022...2026, .sedan, 668, 659, 3.4, 4120, .rwd, "6.2L supercharged V8", .supercharged, 6500, .premium, ["lt4"]),
        c("Cadillac", "CT4-V", "Blackwing", 2022...2026, .sedan, 472, 445, 3.9, 3830, .rwd, "3.6L twin-turbo V6", .turbo, 6500, .premium),
        c("Cadillac", "Escalade-V", nil, 2023...2026, .suv, 682, 653, 4.4, 6600, .awd, "6.2L supercharged V8", .supercharged, 6500, .exotic),
        c("GMC", "Sierra", "AT4X", 2022...2026, .truck, 420, 460, 5.7, 5800, .fourWD, "6.2L V8", .na, 6000, .sport),

        // Dodge / Jeep / Ram
        c("Dodge", "Challenger", "R/T Scat Pack", 2015...2023, .muscle, 485, 475, 4.2, 4250, .rwd, "6.4L V8", .na, 6400, .sport, ["392"]),
        c("Dodge", "Challenger", "SRT Hellcat", 2015...2023, .muscle, 717, 656, 3.6, 4450, .rwd, "6.2L supercharged V8", .supercharged, 6200, .premium, ["hemi"]),
        c("Dodge", "Challenger", "SRT Hellcat Redeye", 2019...2023, .muscle, 797, 707, 3.4, 4490, .rwd, "6.2L supercharged V8", .supercharged, 6500, .premium, ["hemi"]),
        c("Dodge", "Charger", "R/T Scat Pack", 2015...2023, .sedan, 485, 475, 4.3, 4380, .rwd, "6.4L V8", .na, 6400, .sport, ["392"]),
        c("Dodge", "Charger", "SRT Hellcat", 2015...2023, .sedan, 717, 650, 3.6, 4560, .rwd, "6.2L supercharged V8", .supercharged, 6200, .premium, ["hemi"]),
        c("Dodge", "Durango", "SRT Hellcat", 2021...2024, .suv, 710, 645, 3.5, 5710, .awd, "6.2L supercharged V8", .supercharged, 6200, .premium),
        c("Dodge", "Viper", "ACR", 2016...2017, .supercar, 645, 600, 3.5, 3370, .rwd, "8.4L V10", .na, 6400, .exotic),
        c("Jeep", "Wrangler", "Rubicon", 2018...2026, .suv, 285, 260, 7.0, 4450, .fourWD, "3.6L V6", .na, 6400, .sport, ["jl"]),
        c("Jeep", "Wrangler", "Rubicon 392", 2021...2026, .suv, 470, 470, 4.5, 5100, .fourWD, "6.4L V8", .na, 6400, .premium, ["jl"]),
        c("Jeep", "Grand Cherokee", "Trackhawk", 2018...2021, .suv, 707, 645, 3.5, 5360, .awd, "6.2L supercharged V8", .supercharged, 6200, .premium),
        c("Ram", "1500", "TRX", 2021...2024, .truck, 702, 650, 4.5, 6350, .fourWD, "6.2L supercharged V8", .supercharged, 6200, .premium),
        c("Ram", "1500", "Rebel", 2019...2026, .truck, 395, 410, 6.5, 5500, .fourWD, "5.7L V8", .na, 5800, .sport, ["hemi"]),

        // Electric
        c("Tesla", "Model 3", "Performance", 2024...2026, .sedan, 510, 546, 2.9, 4030, .awd, "Dual-motor EV", .electric, 18000, .sport),
        c("Tesla", "Model Y", "Performance", 2020...2026, .suv, 456, 497, 3.5, 4360, .awd, "Dual-motor EV", .electric, 18000, .sport),
        c("Tesla", "Model S", "Plaid", 2021...2026, .sedan, 1020, 1050, 2.0, 4770, .awd, "Tri-motor EV", .electric, 20000, .premium),
        c("Tesla", "Cybertruck", "Cyberbeast", 2024...2026, .truck, 845, 930, 2.6, 6840, .awd, "Tri-motor EV", .electric, 18000, .premium),
        c("Rivian", "R1T", "Quad", 2022...2026, .truck, 835, 908, 3.0, 7150, .awd, "Quad-motor EV", .electric, 16000, .premium),
        c("Hyundai", "Ioniq 5 N", nil, 2025...2026, .hatch, 641, 545, 3.2, 4860, .awd, "Dual-motor EV", .electric, 18000, .sport),

        // Hyundai / Kia / Genesis
        c("Hyundai", "Elantra N", nil, 2022...2026, .sedan, 276, 289, 5.0, 3190, .fwd, "2.0L turbo I4", .turbo, 6750, .economy),
        c("Hyundai", "Veloster N", nil, 2019...2022, .hatch, 275, 260, 5.2, 3100, .fwd, "2.0L turbo I4", .turbo, 6750, .economy),
        c("Kia", "Stinger", "GT", 2018...2023, .sedan, 368, 376, 4.7, 4030, .rwd, "3.3L twin-turbo V6", .turbo, 6500, .sport),
        c("Kia", "EV6", "GT", 2023...2026, .hatch, 576, 545, 3.4, 4870, .awd, "Dual-motor EV", .electric, 18000, .sport),
        c("Genesis", "G70", "3.3T", 2019...2026, .sedan, 365, 376, 4.5, 3890, .rwd, "3.3L twin-turbo V6", .turbo, 6500, .sport),

        // Volkswagen / Alfa
        c("Volkswagen", "Golf GTI", nil, 2022...2026, .hatch, 241, 273, 5.9, 3160, .fwd, "2.0L turbo I4", .turbo, 6800, .economy, ["mk8", "vw", "ea888"]),
        c("Volkswagen", "Golf R", nil, 2022...2026, .hatch, 315, 295, 4.5, 3400, .awd, "2.0L turbo I4", .turbo, 6800, .sport, ["mk8", "vw", "ea888"]),
        c("Volkswagen", "Jetta", "GLI", 2019...2026, .sedan, 228, 258, 5.9, 3200, .fwd, "2.0L turbo I4", .turbo, 6500, .economy, ["vw"]),
        c("Alfa Romeo", "Giulia", "Quadrifoglio", 2017...2026, .sedan, 505, 443, 3.8, 3820, .rwd, "2.9L twin-turbo V6", .turbo, 7300, .premium),

        // Exotics
        c("Lamborghini", "Huracán", "EVO", 2020...2024, .supercar, 631, 443, 2.9, 3420, .awd, "5.2L V10", .na, 8500, .exotic, ["huracan", "lambo"]),
        c("Lamborghini", "Aventador", "SVJ", 2019...2022, .supercar, 759, 531, 2.8, 3360, .awd, "6.5L V12", .na, 8700, .exotic, ["lambo"]),
        c("Lamborghini", "Urus", nil, 2019...2024, .suv, 641, 627, 3.5, 4850, .awd, "4.0L twin-turbo V8", .turbo, 6800, .exotic, ["lambo"]),
        c("Ferrari", "F8 Tributo", nil, 2020...2023, .supercar, 710, 568, 2.9, 3160, .rwd, "3.9L twin-turbo V8", .turbo, 8000, .exotic),
        c("Ferrari", "488", "GTB", 2016...2020, .supercar, 661, 561, 3.0, 3250, .rwd, "3.9L twin-turbo V8", .turbo, 8000, .exotic),
        c("Ferrari", "296", "GTB", 2022...2026, .supercar, 819, 546, 2.9, 3530, .rwd, "3.0L twin-turbo V6 hybrid", .turbo, 8500, .exotic),
        c("Ferrari", "Roma", nil, 2021...2025, .coupe, 612, 561, 3.4, 3800, .rwd, "3.9L twin-turbo V8", .turbo, 7500, .exotic),
        c("McLaren", "720S", nil, 2018...2023, .supercar, 710, 568, 2.7, 3130, .rwd, "4.0L twin-turbo V8", .turbo, 8100, .exotic),
        c("McLaren", "570S", nil, 2016...2021, .supercar, 562, 443, 3.1, 3150, .rwd, "3.8L twin-turbo V8", .turbo, 8500, .exotic),
        c("Aston Martin", "Vantage", nil, 2019...2026, .coupe, 503, 505, 3.5, 3660, .rwd, "4.0L twin-turbo V8", .turbo, 7000, .exotic),
        c("Land Rover", "Range Rover Sport", "SVR", 2018...2022, .suv, 575, 516, 4.3, 5100, .awd, "5.0L supercharged V8", .supercharged, 6500, .exotic),
    ]

    /// Enthusiast favorites shown before the owner types anything.
    static let popularKeys = ["BMW|M3|Competition", "Toyota|GR Supra|3.0", "Dodge|Challenger|SRT Hellcat", "Ford|Mustang|GT", "Porsche|911|Carrera S", "Chevrolet|Corvette|Stingray", "Nissan|GT-R|", "Honda|Civic Type R|", "Subaru|WRX|", "Tesla|Model 3|Performance", "Ram|1500|TRX", "BMW|M5|Competition"]

    static var popular: [CatalogCar] {
        popularKeys.compactMap { key in
            let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            return all.first { $0.make == parts[0] && $0.model == parts[1] && ($0.trim ?? "") == parts[2] }
        }
    }

    static func search(_ query: String) -> [CatalogCar] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return popular }
        let tokens = q.split(separator: " ").map(String.init).filter { Int($0) == nil || $0.count != 4 }
        let yearToken = q.split(separator: " ").compactMap { Int($0) }.first { (1950...2030).contains($0) }
        let scored: [(CatalogCar, Int)] = all.compactMap { car in
            let hay = car.chassisSearch
            var score = 0
            for t in tokens {
                guard hay.contains(t) else { return nil }
                score += hay.hasPrefix(t) ? 3 : 1
                if hay.split(separator: " ").contains(Substring(t)) { score += 2 }
            }
            if let yearToken {
                if car.years.contains(yearToken) { score += 4 } else if tokens.isEmpty { return nil } else { score -= 2 }
            }
            return (car, score)
        }
        return scored.sorted { $0.1 > $1.1 }.map { $0.0 }.prefix(30).map { $0 }
    }

    /// Rough starting numbers for a car that is not in the table. The AI or the owner can replace them.
    static func estimate(year: Int, make: String, model: String, body: BodyStyle, induction: Induction) -> Car {
        let base: (hp: Int, tq: Int, s: Double, lb: Int)
        switch body {
        case .supercar: base = (560, 450, 3.2, 3400)
        case .muscle: base = (420, 410, 4.6, 3800)
        case .coupe: base = (300, 280, 5.2, 3300)
        case .roadster: base = (250, 220, 5.8, 3000)
        case .sedan: base = (250, 270, 6.2, 3500)
        case .hatch: base = (200, 210, 6.8, 3000)
        case .wagon: base = (250, 270, 6.4, 3800)
        case .suv: base = (300, 320, 6.8, 4800)
        case .truck: base = (380, 420, 6.5, 5400)
        case .van: base = (280, 260, 8.0, 4800)
        }
        let engine = induction.label
        let spec = CarSpec(hp: base.hp, torque: base.tq, zeroToSixty: base.s, weight: base.lb, drive: .rwd, engine: engine, induction: induction, redline: induction == .electric ? 16000 : 6500, body: body)
        return Car(year: year, make: make, model: model, trim: nil, spec: spec, source: .estimate, tier: .sport)
    }
}
