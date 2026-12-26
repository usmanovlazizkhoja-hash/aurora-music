import Foundation

/// Playlists of well-known songs of one country, or of the world. AURORA may play their excerpts
/// and open the whole songs on YouTube, but not download them. Free albums of the same country,
/// which can be downloaded, are shown next to them.
enum HitList: String, CaseIterable, Identifiable, Sendable {
    case uzbek, russian, kazakh, turkish, world

    enum Source: Equatable, Sendable {
        /// The numbers of well-known artists in Apple's catalogue. Their songs that are played
        /// most now are loaded each time, so that the playlist stays fresh by itself. Used where
        /// the shop's own chart has few songs of the country.
        case artists([Int], country: String)
        /// The best-selling songs of a country, or of the world.
        case chart(String?)
    }

    var id: Self { self }

    /// The list of the user's own country first.
    static func ordered(own: String? = Locale.current.region?.identifier) -> [HitList] {
        allCases.filter { $0.region == own } + allCases.filter { $0.region != own }
    }

    var title: String {
        switch self {
        case .uzbek: String(localized: "Uzbek hits")
        case .russian: String(localized: "Russian hits")
        case .kazakh: String(localized: "Kazakh hits")
        case .turkish: String(localized: "Turkish hits")
        case .world: String(localized: "World hits")
        }
    }

    /// Albums of the country's musicians in the Internet Archive whose licence lets everybody keep
    /// a copy. They were chosen by hand: the archive has little of such music, and much of it is noise.
    var freeAlbums: [String] {
        switch self {
        case .uzbek: ["jamendo-129315"]
        case .russian: [
            "SCL177", "jamendo-514407", "EXT33", "MIXG034", "SCL192", "jamendo-189624", "SCL140", "SCL161",
            "SCL-SNG010", "jamendo-170148", "noise_195", "SCL093", "SCL083",
        ]
        case .kazakh: ["jamendo-192278"]
        case .turkish: ["jamendo-115068", "jamendo-120914", "jamendo-124190"]
        case .world: []
        }
    }

    var source: Source {
        switch self {
        case .uzbek: .artists(Self.uzbekArtists, country: "uz")
        case .russian: .artists(Self.russianArtists, country: "ru")
        case .kazakh: .artists(Self.kazakhArtists, country: "kz")
        case .turkish: .chart("TR")
        case .world: .chart(nil)
        }
    }

    private var region: String {
        switch self {
        case .uzbek: "UZ"
        case .russian: "RU"
        case .kazakh: "KZ"
        case .turkish: "TR"
        case .world: "001"
        }
    }

    private static let uzbekArtists = [
            1_474_374_135, 1_572_649_621, 6_908_904, 1_007_353_389, 1_546_872_603, 739_090_071,
            598_034_635, 1_252_649_099, 598_034_104, 714_036_819, 1_373_787_166, 616_153_610,
            588_460_870, 1_261_316_246, 628_046_421, 1_383_630_707, 1_510_997_503, 318_192_008,
            454_276_450, 513_749_141, 588_460_995, 490_410_773, 1_308_957_061, 4_221_631,
            588_460_881, 598_034_639, 1_010_711_186, 700_416_181, 531_214_811, 694_623_019,
            598_034_416, 598_034_644
    ]

    private static let russianArtists = [
            1_603_420_021, 1_657_206_517, 1_444_702_518, 1_533_434_174, 1_563_426_461, 1_222_992_819,
            818_678_567, 1_451_351_592, 1_459_789_880, 1_101_147_912, 1_133_504_399, 1_206_741_918,
            1_372_953_342, 166_747_511, 594_629_011, 948_029_024, 621_768_190, 355_118_630,
            1_216_864_141, 1_073_575_628, 367_570_856, 160_343_465, 1_104_157_208, 255_133_049,
            101_927_659, 863_244_534, 380_174_444, 548_623_459, 83_741_585, 1_479_626_901,
            1_453_853_357
    ]

    private static let kazakhArtists = [
            1_230_538_404, 837_847_154, 1_486_813_384, 885_269_979, 1_645_070_262, 515_898_220, 1_471_393_311,
            1_454_293_500, 1_457_898_868, 1_070_879_453, 1_367_489_232
    ]
}
