import Foundation

/// Uygulama ile root servisi arasında paylaşılan sabitler ve modeller.
enum CL {
    static let supportDir = "/Library/Application Support/SvS.Batarya"
    static let configPath = supportDir + "/config.json"
    static let statePath  = supportDir + "/state.json"
    /// Uygulama ayar değiştirince bunu yayınlar; servis hemen yeniden değerlendirir.
    static let configChanged = "com.svs.batarya.config"
    /// Servis durumu güncelleyince bunu yayınlar; uygulama simgeyi yeniler.
    static let stateChanged  = "com.svs.batarya.state"
    /// Uygulama ekran uyuyunca durumu 1, uyanınca 0 yapar (servis okur).
    static let displayAsleep = "com.svs.batarya.display"
    /// Uygulama harici ekran durumunu yazar: 0 = bilinmiyor, 1 = yok, 2 = var.
    static let externalDisplay = "com.svs.batarya.external"

    static let upperRange = 30...100
    static let lowerRange = 5...95
    static let minGap = 5
}

/// Takılıyken Mac gücü nereden alsın?
enum PowerSource: String, Codable {
    /// Pilden çalış: üst limitte şarj aleti kesilir, alt limite inince yeniden şarj edilir.
    case battery
    /// Kablodan çalış: pil üst limitte bekler (ne dolar ne boşalır); kablo yetmezse pil takviye eder.
    case cable
}

struct LimiterConfig: Codable, Equatable {
    var enabled: Bool = true
    var source: PowerSource = .battery
    var upper: Int = 80   // bu seviyeye ulaşınca şarj durur
    var lower: Int = 20   // bu seviyeye inince şarj yeniden başlar
    /// Şarj durdurulmuşken macOS kendini pilde sanar ve kapak kapanınca uyur
    /// (harici ekran kapanır). Açıksa, takılıyken uyku engellenir.
    var keepAwakeLidClosed: Bool = true

    init() {}

    // Eski config.json'da olmayan alanlar varsayılan değeri alır.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LimiterConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        source = try c.decodeIfPresent(PowerSource.self, forKey: .source) ?? d.source
        upper = try c.decodeIfPresent(Int.self, forKey: .upper) ?? d.upper
        lower = try c.decodeIfPresent(Int.self, forKey: .lower) ?? d.lower
        keepAwakeLidClosed = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeLidClosed) ?? d.keepAwakeLidClosed
    }

    /// Geçersiz/uç değerleri güvenli aralığa çeker.
    func sanitized() -> LimiterConfig {
        var c = self
        c.upper = min(max(c.upper, CL.upperRange.lowerBound), CL.upperRange.upperBound)
        c.lower = min(max(c.lower, CL.lowerRange.lowerBound), c.upper - CL.minGap)
        return c
    }
}

enum LimiterMode: String, Codable {
    case off       // pasif: normal şarj
    case charging  // üst limite kadar şarj ediliyor
    case holding   // şarj durduruldu, alt limite inmesi bekleniyor
    case draining  // kablo modu: pil limitin üstünde, limite kadar pilden çalışılıyor
    case sailing   // kablo modu: prizden çalışılıyor, pil limitte bekliyor

    /// Bu modda şarj aleti (CHIE) kesilir ve Mac pilden çalışır.
    var cutsAdapter: Bool { self == .holding || self == .draining }
}

/// Anlık elektrik değerleri (pil yöneticisi ~60 sn'de bir günceller).
struct PowerReadings: Codable {
    var adapterVolts: Double?
    var adapterAmps: Double?
    var adapterRatedWatts: Double?
    var batteryVolts: Double?
    /// + şarj oluyor, − boşalıyor.
    var batteryAmps: Double?
    var batteryWatts: Double? { batteryVolts.flatMap { v in batteryAmps.map { v * $0 } } }
}

struct LimiterState: Codable {
    var mode: LimiterMode
    var percent: Int
    /// Pilin gerçek doluluğu (macOS ~%95 üstünü %100 gösterir).
    var rawPercent: Double?
    var adapterDisabled: Bool
    var pluggedIn: Bool
    /// Servis `pmset disablesleep 1` uyguladı mı (yeniden başlarken geri almak için).
    var sleepDisabledByUs: Bool?
    /// Son ~30 sn ortalaması: adaptörden gelen ve Mac'in harcadığı güç (W).
    var adapterWatts: Double?
    var systemWatts: Double?
    var power: PowerReadings?
    /// macOS'un kendi şarj sınırı (pmset -g battlimit); yoksa nil.
    var nativeLimit: Int?
    /// Kablo modunda pilin bekletildiği seviye.
    var holdLevel: Int?
    var config: LimiterConfig
    var error: String?
    var updated: Date
}

extension JSONEncoder {
    static let cl: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }()
}
extension JSONDecoder {
    static let cl: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
