import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Günlük

let dateFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
func log(_ s: String) {
    FileHandle.standardError.write("\(dateFmt.string(from: Date())) \(s)\n".data(using: .utf8)!)
}

// MARK: - Donanım

/// SMC "CHIE" anahtarı: 0x08 = harici güç (şarj aleti) devre dışı, 0x00 = normal.
enum Adapter {
    static func isDisabled() -> Bool? {
        var buf = [UInt8](repeating: 0, count: 32)
        guard smc_read("CHIE", &buf) >= 1 else { return nil }
        return buf[0] & 0x08 != 0
    }
    @discardableResult
    static func set(disabled: Bool) -> Bool {
        var b: UInt8 = disabled ? 0x08 : 0x00
        let r = smc_write("CHIE", &b, 1)
        if r != 0 { log("CHIE yazılamadı: \(r)") }
        return r == 0
    }
}

enum Battery {
    /// Menü çubuğunda görünen yüzdeyle aynı değer.
    static func percent() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Int((Double(cur) / Double(max) * 100).rounded())
        }
        return nil
    }

    /// macOS şu an prizden beslendiğini mi düşünüyor? (CHIE=08 iken "Battery Power" der.)
    static func onACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPMACPowerKey
    }

    /// Gerçek doluluk: AppleRawCurrentCapacity / AppleRawMaxCapacity.
    static func rawPercent() -> Double? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        func num(_ k: String) -> Double? {
            (IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue
        }
        guard let cur = num("AppleRawCurrentCapacity"), let max = num("AppleRawMaxCapacity"), max > 0 else { return nil }
        return (cur / max * 1000).rounded() / 10
    }

    /// Şarj aleti yazılımla kapatılmış olsa bile fiziksel olarak takılı mı?
    /// CHIE=08 iken macOS "ExternalConnected=No" der; SMC "AC-W" ise takılıyken 1 kalır.
    static func pluggedIn() -> Bool {
        var buf = [UInt8](repeating: 0, count: 32)
        if smc_read("AC-W", &buf) >= 1 {
            return Int8(bitPattern: buf[0]) > 0
        }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return false }
        defer { IOObjectRelease(svc) }
        for key in ["AppleRawExternalConnected", "ExternalConnected"] {
            if let v = IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool {
                return v
            }
        }
        return false
    }
}

/// Kablo ve pilin anlık gerilim/akım değerleri (AppleSmartBattery, ~60 sn'de bir güncellenir).
enum Power {
    static func read() -> PowerReadings {
        var r = PowerReadings()
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return r }
        defer { IOObjectRelease(svc) }
        func prop(_ k: String) -> Any? {
            IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        if let v = (prop("Voltage") as? NSNumber)?.doubleValue { r.batteryVolts = v / 1000 }
        if let a = prop("Amperage") as? NSNumber { r.batteryAmps = Double(a.int64Value) / 1000 }   // işaretli (mA)
        if let t = prop("PowerTelemetryData") as? [String: Any] {
            if let v = (t["SystemVoltageIn"] as? NSNumber)?.doubleValue { r.adapterVolts = v / 1000 }
            if let a = (t["SystemCurrentIn"] as? NSNumber)?.doubleValue { r.adapterAmps = a / 1000 }
        }
        if let ad = prop("AdapterDetails") as? [String: Any], let w = (ad["Watts"] as? NSNumber)?.doubleValue, w > 0 {
            r.adapterRatedWatts = w
        }
        return r
    }
}

/// macOS'un kendi şarj sınırı (Sistem Ayarları › Pil › Şarj sınırı). Sınırın üstündeyken Mac
/// prizden çalışır, pil şarj olmaz; ürün yazılımı uykuda da uygular. root tercihine yazılır,
/// PowerUIAgent bildirimi görünce uygular.
enum NativeLimit {
    static let domain = "com.apple.smartcharging.topoffprotection" as CFString
    static let changed = "com.apple.smartcharging.defaultschanged"

    /// Şu an etkin sınır; yoksa nil.
    static func current() -> Int? {
        let v = pm_manual_charge_limit()
        return v > 0 ? Int(v) : nil
    }

    private static func write(enabled: Bool, value: Int) {
        CFPreferencesSetValue("MCLFeatureState" as CFString, (enabled ? 1 : 0) as CFNumber, domain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSetValue("mclLimitValue" as CFString, value as CFNumber, domain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        notify_post(changed)
    }

    private static var generation = 0

    /// nil = sınırı kaldır.
    static func set(_ limit: Int?) {
        generation += 1
        if let limit {
            write(enabled: true, value: limit)
        } else {
            // Yalnızca "kapalı" yazmak etkin sınırı kaldırmıyor: önce %100 (sınırsız) uygula, sonra kapat.
            write(enabled: true, value: 100)
            let g = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if g == generation { write(enabled: false, value: 100) }   // arada yeni sınır yazıldıysa dokunma
            }
        }
    }
}

var nativeLimitApplied: Int?? = .none     // son uyguladığımız değer (.none = henüz uygulanmadı)
var nativeLimitLastCheck = Date.distantPast
var nativeLimitNow: Int? = nil

/// Kablo modunda pilin bekletildiği seviye: pil indikçe aşağı iner, hiç yukarı çıkmaz
/// (bu yüzden pil, yeniden şarj sınırına inene kadar şarj olmaz).
var cableHold: Int? = nil
/// Bekletme seviyesinin üstüne çıkış sayısı (macOS sınırı uygulamıyor mu?).
var holdOvershootLogged = false

/// macOS'un şarj sınırı ne olmalı?
///  • Pasif: yok.  • Pil modu: üst limit (uykuda bile limitin üstüne şarj olmaz).
///  • Kablo modu: inerken/şarj ederken üst limit, beklerken pilin o anki seviyesi (şarj olmaz).
func desiredNativeLimit() -> Int? {
    guard config.enabled else { return nil }
    if config.source == .cable, mode == .sailing, let h = cableHold { return h }
    return config.upper
}

/// macOS kalibrasyon vb. için sınırı değiştirirse dakikada bir kontrolde yeniden uygulanır.
func syncNativeLimit(force: Bool = false) {
    // Şarj aleti kesikken macOS kendini prizden çıkmış sayıp sınırı siler ve yenisini tutmaz;
    // o sırada uğraşma, şarj aleti açılınca baştan uygula.
    if config.enabled, Adapter.isDisabled() == true {
        nativeLimitApplied = .none
        return
    }
    let want = desiredNativeLimit()
    let now = Date()
    let changedWant = nativeLimitApplied.map { $0 != want } ?? true
    guard force || changedWant || now.timeIntervalSince(nativeLimitLastCheck) >= 60 else { return }
    nativeLimitLastCheck = now
    nativeLimitNow = NativeLimit.current()
    let normalizedNow = (nativeLimitNow == 100) ? nil : nativeLimitNow
    if normalizedNow != want {
        if !changedWant { log("macOS şarj sınırı değişmiş (\(nativeLimitNow.map { "%\($0)" } ?? "yok")); yeniden uygulanıyor") }
        NativeLimit.set(want)
        log("macOS şarj sınırı: \(want.map { "%\($0)" } ?? "kaldırıldı")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            nativeLimitNow = NativeLimit.current()
            log("macOS şarj sınırı doğrulama: \(nativeLimitNow.map { "%\($0)" } ?? "yok")")
        }
    }
    nativeLimitApplied = .some(want)
}

/// Kapak kapalıyken uykuyu engeller (harici ekran açık kalsın).
enum Sleep {
    /// Sistemin gerçek "SleepDisabled" ayarı (pmset -g). Kayıtlı duruma değil buna güvenilir:
    /// başka bir süreç / eski sürüm ayarı değiştirmiş olabilir.
    static func isDisabled() -> Bool? {
        switch pm_sleep_disabled() {
        case 1: return true
        case 0: return false
        default: return nil
        }
    }

    static func set(disabled: Bool) -> Bool {
        // posix_spawn + waitpid: Process.waitUntilExit run loop'u döndürür ve
        // evaluate() iç içe çağrılabilirdi; bu engelleyici bekleme araya olay sokmaz.
        let args = ["/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"]
        var cargs = args.map { strdup($0) } + [nil]
        defer { cargs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, args[0], nil, nil, &cargs, environ)
        guard rc == 0 else { log("pmset çalıştırılamadı: \(rc)"); return false }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        let code = (status >> 8) & 0xff
        if code != 0 { log("pmset hata kodu \(code)") }
        return code == 0
    }
}

/// Kapak durumu, kullanıcı hareketsizliği ve (uygulamanın bildirdiği) ekran durumu.
enum Presence {
    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return (IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool) ?? false
    }

    /// Son klavye/fare hareketinden bu yana geçen süre (sn).
    static func hidIdleSeconds() -> Double? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        guard let v = IORegistryEntryCreateCFProperty(s, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber else { return nil }
        return v.doubleValue / 1_000_000_000
    }

    private static var displayToken: Int32 = {
        var t: Int32 = 0
        notify_register_check(CL.displayAsleep, &t)
        return t
    }()

    /// Menü çubuğu uygulaması ekran uyuyunca 1, uyanınca 0 yazar.
    static func displayAsleep() -> Bool {
        var s: UInt64 = 0
        notify_get_state(displayToken, &s)
        return s == 1
    }

    private static var externalToken: Int32 = {
        var t: Int32 = 0
        notify_register_check(CL.externalDisplay, &t)
        return t
    }()

    /// Harici ekran bağlı mı? Uygulama bildirmediyse nil.
    static func externalDisplay() -> Bool? {
        var s: UInt64 = 0
        notify_get_state(externalToken, &s)
        switch s {
        case 1: return false
        case 2: return true
        default: return nil
        }
    }
}

/// Pil yöneticisinin biriken enerji sayaçları. Pil verileri (anlık akım dahil) ~60 sn'de bir
/// güncellenir; ortalamalar iki güncelleme arasındaki sayaç farkından hesaplanır.
enum Telemetry {
    struct Sample { let inAcc, inCnt, loadAcc, loadCnt: Double }
    static func sample() -> Sample? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        guard let d = IORegistryEntryCreateCFProperty(svc, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { return nil }
        func n(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        guard let a = n("AccumulatedSystemPowerIn"), let b = n("SystemPowerInAccumulatorCount"),
              let c = n("AccumulatedSystemLoad"), let e = n("SystemLoadAccumulatorCount") else { return nil }
        return Sample(inAcc: a, inCnt: b, loadAcc: c, loadCnt: e)
    }
}

var lastTelemetry: Telemetry.Sample? = nil
var adapterWatts: Double? = nil   // son aralıkta adaptörden gelen ortalama güç
var systemWatts: Double? = nil    // son aralıkta Mac'in harcadığı ortalama güç
var leakStrikes = 0

/// Bekçi: şarj aleti kapalı olması gerekirken adaptörden güç geliyorsa yeniden uygular.
func telemetryCheck() {
    guard let s = Telemetry.sample() else { return }
    defer { lastTelemetry = s }
    guard let p = lastTelemetry, s.inCnt > p.inCnt, s.loadCnt > p.loadCnt else { return }
    adapterWatts = (s.inAcc - p.inAcc) / (s.inCnt - p.inCnt) / 1000
    systemWatts = (s.loadAcc - p.loadAcc) / (s.loadCnt - p.loadCnt) / 1000

    // Uyandırma/bekçi açıklığını içeren ölçüm aralığını sayma (veri 60 sn gecikmeli).
    let recentPulse = Date().timeIntervalSince(lastPulseAt) < 130
    if mode.cutsAdapter, Adapter.isDisabled() == true, !recentPulse, (adapterWatts ?? 0) > 3 {
        leakStrikes += 1
    } else {
        leakStrikes = 0
    }
    if leakStrikes >= 2 {   // ~60 sn'lik 2 güncelleme üst üste = ~2 dk
        leakStrikes = 0
        log(String(format: "Bekçi: şarj durdurulmuş olmasına rağmen adaptörden %.1f W geliyor; şarj aleti yeniden kapatılıyor", adapterWatts ?? 0))
        pulseWaitingForWake = false
        wakePulseUntil = Date().addingTimeInterval(3)     // 3 sn aç, checkPulseEnd sonra kapatır
        lastPulseAt = wakePulseUntil
        evaluate(reason: "bekçi")
    }
}

// MARK: - Mantık

/// Pil bu seviyenin altına inerse ayar ne olursa olsun şarja izin verilir.
let safetyFloor = 5

var config = LimiterConfig()
var mode: LimiterMode = .off
var sleepDisabledByUs = false
/// Uyku engelini kaldırmayı bekliyoruz: macOS'un şarj aletini (prizi) görmesini bekle.
var sleepRelease: (since: Date, acSeen: Date?)? = nil
var sleepReleaseScheduled = false

/// Kapak kapalı + şarj durdurulmuşken macOS kendini pilde sanar ve uyuyan harici ekranı
/// klavye/fareyle uyandırmaz. Bu yüzden o durumda ekranın uyumasını engelleriz (DisplayAwake).
/// Ekran yine de uyuduysa (ör. elle kilitleme) kullanıcı dönünce şarj aletini birkaç saniye
/// açıp ekranı uyandırırız; ekran uyanır uyanmaz şarj aleti yeniden kapatılır.
let wakePulseMax = 15.0
let wakePulseAfterWake = 3.0
var pulseWaitingForWake = false
/// Uygulama çalışmıyorsa (ekran durumu bilinmiyorsa) bu kadar hareketsizlik "ekran uyudu" sayılır.
let fallbackIdleSeconds = 600.0
var wakePulseUntil = Date.distantPast
/// Son açıklığın bitişi (bekçi, bu ölçüm aralığını sızıntı saymasın).
var lastPulseAt = Date.distantPast
var lastIdle = 0.0
var displayWasAsleep = false
var lastPlugged: Bool? = nil
var lastLid: Bool? = nil

/// Saniyelik kontrol: kablo takma/çıkarma (şarj aleti kapalıyken macOS bunu bildirmez)
/// ve kapak kapalıyken kullanıcının geri dönüşü.
func fastCheck() {
    let plugged = Battery.pluggedIn()
    if lastPlugged != nil, plugged != lastPlugged {
        lastPlugged = plugged
        evaluate(reason: plugged ? "kablo takıldı" : "kablo çıkarıldı")
    }
    lastPlugged = plugged
    let lid = Presence.lidClosed()
    if lastLid != nil, lid != lastLid {
        lastLid = lid
        evaluate(reason: lid ? "kapak kapandı" : "kapak açıldı")
    }
    lastLid = lid
    checkUserReturn()
    checkPulseEnd()
}

func checkUserReturn() {
    guard let idle = Presence.hidIdleSeconds() else { return }
    let asleep = Presence.displayAsleep()
    defer { lastIdle = idle; displayWasAsleep = asleep }

    let userReturned = idle < 3 && (displayWasAsleep || asleep || lastIdle >= fallbackIdleSeconds)
    guard userReturned, mode.cutsAdapter, config.enabled, config.keepAwakeLidClosed,
          Date() >= wakePulseUntil, Adapter.isDisabled() == true,
          Presence.lidClosed(), Battery.pluggedIn() else { return }

    // Uygulama ekranın uyuduğunu bildirdiyse uyandığı an kısaltırız; bilmiyorsak en fazla 15 sn.
    pulseWaitingForWake = asleep || displayWasAsleep
    wakePulseUntil = Date().addingTimeInterval(pulseWaitingForWake ? wakePulseMax : 8)
    log("Kapak kapalı, kullanıcı döndü: ekran uyansın diye şarj aleti kısa süre açılıyor")
    evaluate(reason: "uyandırma")
}

/// Uyandırma sürerken: ekran uyandıysa birkaç saniye sonra, değilse süre dolunca şarj aletini kapat.
func checkPulseEnd() {
    let now = Date()
    guard wakePulseUntil != .distantPast else { return }
    if pulseWaitingForWake, !Presence.displayAsleep() {
        pulseWaitingForWake = false
        wakePulseUntil = min(wakePulseUntil, now.addingTimeInterval(wakePulseAfterWake))
        log("Ekran uyandı; şarj aleti \(Int(wakePulseAfterWake)) sn sonra yeniden kapatılacak")
    }
    lastPulseAt = max(lastPulseAt, min(now, wakePulseUntil))
    if now >= wakePulseUntil {
        wakePulseUntil = .distantPast
        pulseWaitingForWake = false
        evaluate(reason: "uyandırma bitti")
    }
}

/// Kapak kapalı + harici ekran + şarj durdurulmuşken ekranın kendiliğinden uyumasını engeller
/// (uyursa macOS onu şarj aleti açılmadan uyandıramaz).
enum DisplayAwake {
    private static var id: IOPMAssertionID = 0
    static var active: Bool { id != 0 }
    static func set(_ on: Bool) {
        if on, id == 0 {
            var newID: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "SvS.Batarya: kapak kapalı, harici ekran açık kalsın" as CFString,
                                           &newID) == kIOReturnSuccess {
                id = newID
                log("Harici ekranın uyuması engellendi (kapak kapalı, şarj durdurulmuş)")
            }
        } else if !on, id != 0 {
            IOPMAssertionRelease(id)
            id = 0
            log("Ekran uyku engeli kaldırıldı")
        }
    }
}

func loadConfig() {
    guard let data = FileManager.default.contents(atPath: CL.configPath) else { return }
    do { config = try JSONDecoder.cl.decode(LimiterConfig.self, from: data).sanitized() }
    catch { log("config.json okunamadı, son geçerli ayar kullanılıyor: \(error)") }
}

func restoreMode() {
    guard let data = FileManager.default.contents(atPath: CL.statePath),
          let s = try? JSONDecoder.cl.decode(LimiterState.self, from: data) else { return }
    mode = s.mode
    sleepDisabledByUs = s.sleepDisabledByUs ?? false
}

func evaluate(reason: String) {
    loadConfig()
    guard let pct = Battery.percent() else { log("Pil yüzdesi okunamadı"); return }
    let old = mode

    // Kablo modundan pil moduna geçiş: aşağıdaki kurallarla baştan değerlendir.
    if config.source == .battery, mode == .draining || mode == .sailing { mode = .off }

    if !config.enabled {
        mode = .off
    } else if config.source == .cable {
        // Kablo modu:
        //  • limitin üstünde: bir kez limite kadar pilden çalış (draining)
        //  • yeniden şarj sınırına indiyse: üst limite kadar şarj et (charging)
        //  • arada: kablodan çalış, pili olduğu seviyede beklet, şarj etme (sailing)
        // (üstte 2 puan pay: macOS sınırı pili tam limitte tutarken gidip gelmesin.)
        if pct >= config.upper + 2 || (mode == .draining && pct > config.upper) {
            mode = .draining
        } else if pct <= config.lower || pct <= safetyFloor {
            mode = .charging
        } else if mode == .charging && pct < config.upper {
            mode = .charging                      // şarj sürüyor: üst limite kadar
        } else {
            if mode != .sailing { cableHold = nil; holdOvershootLogged = false }
            mode = .sailing
        }
        if mode == .sailing {
            let level = min(pct, config.upper)
            if let h = cableHold, pct >= h + 2, !holdOvershootLogged {
                holdOvershootLogged = true
                log("Uyarı: pil bekletme seviyesinin (%\(h)) üstüne çıktı (%\(pct)); macOS bu seviyedeki sınırı uygulamıyor olabilir")
            }
            cableHold = min(cableHold ?? level, level)
        } else {
            cableHold = nil
        }
    } else if pct >= config.upper {
        cableHold = nil
        mode = .holding
    } else if pct <= config.lower || pct <= safetyFloor {
        mode = .charging
    } else if mode == .off {
        mode = .charging      // yeni aktif edildi, aradaki bir seviyede: üst limite kadar şarj et
    }                          // aksi halde mevcut mod korunur (histerezis)

    if old != mode { log("[\(reason)] %\(pct): \(old.rawValue) -> \(mode.rawValue) (limit \(config.lower)-\(config.upper), aktif=\(config.enabled))") }

    // Uyku politikası (yalnızca şarj aleti fiziksel olarak takılıyken):
    //  • Şarj aşaması: limite ulaşana kadar uyuma — uykuda servis çalışmaz, pil %100'e dolardı.
    //  • Şarj durdurulmuş + harici ekran: kapak kapanınca uyuma — macOS kendini pilde sanıp
    //    harici ekranı kapatırdı. Harici ekran yoksa (ör. sadece şarj aleti) normal uyur.
    let plugged = Battery.pluggedIn()
    let external = Presence.externalDisplay()
    let wantNoSleep: Bool = {
        guard config.enabled, plugged else { return false }
        switch mode {
        case .charging: return config.source == .battery   // kablo modunda sınırı macOS uykuda da uygular
        case .holding, .draining: return config.keepAwakeLidClosed && (external ?? true)
        case .off, .sailing: return false
        }
    }()
    // Uyandırma sırasında şarj aleti kısa süre açık kalır.
    let wantDisabled = mode.cutsAdapter && Date() >= wakePulseUntil
    let extText = external.map { $0 ? "var" : "yok" } ?? "bilinmiyor"
    DisplayAwake.set(wantNoSleep && mode.cutsAdapter && external == true && Presence.lidClosed())

    // Gerçek sistem ayarıyla eşitle: engel sistemde yoksa (ör. eski sürüm kaldırmışsa) yeniden uygulanır.
    if sleepDisabledByUs, Sleep.isDisabled() == false {
        log("Uyku engeli sistemde bulunamadı (başka bir süreç kaldırmış); yeniden değerlendiriliyor")
        sleepDisabledByUs = false
    }

    // SIRA ÖNEMLİ: kapak kapalıyken macOS'un kendini "pilde ve uyku serbest" sandığı bir an olursa uyur.
    // 1) Uyku engeli gerekiyorsa, şarj aletine dokunmadan ÖNCE uygula.
    if wantNoSleep && !sleepDisabledByUs, Sleep.set(disabled: true) {
        sleepDisabledByUs = true
        sleepRelease = nil
        log("Uyku engellendi (\(mode == .charging ? "limite kadar şarj için" : "kapak kapalıyken harici ekran için")) — takılı=\(plugged) harici ekran=\(extText)")
    }

    // 2) Şarj aleti.
    var error: String? = nil
    if let cur = Adapter.isDisabled() {
        if cur != wantDisabled, !Adapter.set(disabled: wantDisabled) {
            error = "SMC'ye yazılamadı"
        }
    } else {
        error = "SMC okunamadı"
    }

    // macOS şarj sınırı (şarj aleti açıkken uygulanabilir). Şarj aleti yeni açıldıysa macOS'un
    // prizi görmesi biraz sürer: birkaç saniye sonra bir kez daha dene.
    let wasApplied = nativeLimitApplied
    syncNativeLimit()
    if wasApplied == nil, nativeLimitApplied != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { syncNativeLimit(force: true) }
    }

    // 3) Uyku serbest kalacaksa: şarj aleti açıldıktan sonra macOS prizi görene kadar bekle.
    if !wantNoSleep && sleepDisabledByUs {
        let now = Date()
        if sleepRelease == nil { sleepRelease = (since: now, acSeen: nil) }
        if Battery.onACPower(), sleepRelease!.acSeen == nil { sleepRelease!.acSeen = now }
        let acSettled = sleepRelease!.acSeen.map { now.timeIntervalSince($0) >= 3 } ?? false
        let timedOut = now.timeIntervalSince(sleepRelease!.since) >= 20   // ör. harici ekran yokken: priz hiç görünmez
        if acSettled || timedOut || !plugged {
            if Sleep.set(disabled: false) {
                sleepDisabledByUs = false
                sleepRelease = nil
                log("Uyku normale döndü — takılı=\(plugged) harici ekran=\(extText)")
            }
        } else if !sleepReleaseScheduled {
            sleepReleaseScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                sleepReleaseScheduled = false
                evaluate(reason: "uyku serbest bırakma")
            }
        }
    } else if wantNoSleep {
        sleepRelease = nil
    }

    let state = LimiterState(mode: mode, percent: pct, rawPercent: Battery.rawPercent(),
                             adapterDisabled: Adapter.isDisabled() ?? false,
                             pluggedIn: plugged,
                             sleepDisabledByUs: sleepDisabledByUs,
                             adapterWatts: adapterWatts, systemWatts: systemWatts,
                             power: Power.read(), nativeLimit: nativeLimitNow, holdLevel: cableHold,
                             config: config, error: error, updated: Date())
    if let data = try? JSONEncoder.cl.encode(state) {
        try? data.write(to: URL(fileURLWithPath: CL.statePath), options: .atomic)
        chmod(CL.statePath, 0o644)
    }
    notify_post(CL.stateChanged)
}

func shutdown(_ sig: String) -> Never {
    Adapter.set(disabled: false)   // servis dururken şarj aleti asla kapalı kalmasın
    // Uyku ayarına dokunulmaz: güncelleme sırasında kapağı kapalı Mac uyumasın.
    // Yeni servis başlayınca yeniden değerlendirir; kaldırma betiği ayrıca sıfırlar.
    log("\(sig) alındı, şarj aleti yeniden etkinleştirildi, çıkılıyor (uyku ayarı korunuyor)")
    exit(0)
}

// MARK: - Başlangıç

guard getuid() == 0 else { log("Bu servis root olarak çalışmalı"); exit(1) }
guard smc_open() else { log("AppleSMC açılamadı"); exit(1) }
guard Adapter.isDisabled() != nil else { log("Bu Mac'te CHIE anahtarı yok; desteklenmiyor"); exit(1) }

try? FileManager.default.createDirectory(atPath: CL.supportDir, withIntermediateDirectories: true)
restoreMode()
log("Başladı")
evaluate(reason: "başlangıç")

// Sinyaller: launchd durdururken şarj aletini geri aç.
signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN)
let sigSources = [(SIGTERM, "SIGTERM"), (SIGINT, "SIGINT")].map { (num, name) -> DispatchSourceSignal in
    let s = DispatchSource.makeSignalSource(signal: num, queue: .main)
    s.setEventHandler { shutdown(name) }
    s.resume()
    return s
}

// Uygulamadan gelen ayar değişikliği bildirimi.
var notifyToken: Int32 = 0
notify_register_dispatch(CL.configChanged, &notifyToken, .main) { _ in evaluate(reason: "ayar") }

// Güç kaynağı değişince (takma/çıkarma, yüzde değişimi) hemen değerlendir.
if let src = IOPSNotificationCreateRunLoopSource({ _ in evaluate(reason: "güç") }, nil)?.takeRetainedValue() {
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
}

// Yedek olarak periyodik kontrol.
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now() + 30, repeating: 30)
timer.setEventHandler { telemetryCheck(); evaluate(reason: "zamanlayıcı") }
timer.resume()

// Kapak kapalıyken kullanıcının dönüşünü yakalamak için saniyelik hafif kontrol.
let presenceTimer = DispatchSource.makeTimerSource(queue: .main)
presenceTimer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
presenceTimer.setEventHandler { fastCheck() }

// Uygulama harici ekran bağlanınca/çıkınca bildirir.
var externalNotifyToken: Int32 = 0
notify_register_dispatch(CL.externalDisplay, &externalNotifyToken, .main) { _ in evaluate(reason: "ekran değişti") }
presenceTimer.resume()

withExtendedLifetime((sigSources, timer, presenceTimer)) { CFRunLoopRun() }
