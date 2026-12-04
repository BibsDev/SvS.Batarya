import SwiftUI
import IOKit.ps

@main
struct SvSBataryaApp: App {
    @StateObject private var model = LimiterModel()

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(model)
        } label: {
            Image(systemName: model.iconName)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Güncelleme

extension Updater {
    /// GitHub'daki Resources/Info.plist sürümüyle karşılaştırılır; kurulum sudo ister.
    static let batarya = Updater(.init(repo: "BibsDev/SvS.Batarya", plistPath: "Resources/Info.plist", needsAdmin: true))
}

// MARK: - Model

@MainActor
final class LimiterModel: ObservableObject {
    @Published var config = LimiterConfig()
    @Published var state: LimiterState?
    @Published var writeError: String?

    private var token: Int32 = 0
    private var timer: Timer?

    init() {
        loadConfig()
        loadState()
        notify_register_dispatch(CL.stateChanged, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadState() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadState() }
        }
        watchDisplaySleep()
        watchExternalDisplay()
        // Açılışta ve 6 saatte bir GitHub'dan sürüm kontrolü; yeni sürüm ilk görülünce uyarı penceresi.
        Updater.batarya.startPeriodicChecks { _ in
            UpdatePrompt.show(appName: "SvS.Batarya", updater: .batarya)
        }
    }

    // Ekran uyku durumunu servise bildirir: kapak kapalıyken ekran uyuduysa,
    // kullanıcı dönünce servis şarj aletini kısa süre açıp ekranı uyandırır.
    private var displayToken: Int32 = 0
    private func watchDisplaySleep() {
        notify_register_check(CL.displayAsleep, &displayToken)
        setDisplayAsleep(false)
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setDisplayAsleep(true) }
        }
        nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setDisplayAsleep(false) }
        }
    }
    private func setDisplayAsleep(_ asleep: Bool) {
        notify_set_state(displayToken, asleep ? 1 : 0)
        notify_post(CL.displayAsleep)
    }

    // Harici ekran bağlı mı? Servis, harici ekran yokken kapak kapanınca Mac'in uyumasına izin verir.
    private var externalToken: Int32 = 0
    private func watchExternalDisplay() {
        notify_register_check(CL.externalDisplay, &externalToken)
        reportExternalDisplay()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportExternalDisplay() }
        }
    }
    private func reportExternalDisplay() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        let external = ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
        notify_set_state(externalToken, external ? 2 : 1)
        notify_post(CL.externalDisplay)
    }

    /// Servis son 90 sn içinde durum yazdıysa çalışıyor kabul edilir.
    var daemonRunning: Bool {
        guard let s = state else { return false }
        return Date().timeIntervalSince(s.updated) < 90
    }

    var iconName: String {
        guard daemonRunning, let s = state else { return "exclamationmark.triangle" }
        switch s.mode {
        case .off:      return "bolt.slash.circle"
        case .charging: return "bolt.circle.fill"
        case .holding:  return "pause.circle.fill"
        case .draining: return "arrow.down.circle.fill"
        case .sailing:  return "powerplug.fill"
        }
    }

    func loadConfig() {
        if let d = FileManager.default.contents(atPath: CL.configPath),
           let c = try? JSONDecoder.cl.decode(LimiterConfig.self, from: d) {
            config = c.sanitized()
        }
    }

    func loadState() {
        if let d = FileManager.default.contents(atPath: CL.statePath),
           let s = try? JSONDecoder.cl.decode(LimiterState.self, from: d) {
            state = s
        }
    }

    func update(_ change: (inout LimiterConfig) -> Void) {
        var c = config
        change(&c)
        c = c.sanitized()
        config = c
        do {
            // .atomic kullanılmıyor: dosyanın root:admin sahipliği korunsun.
            try JSONEncoder.cl.encode(c).write(to: URL(fileURLWithPath: CL.configPath))
            writeError = nil
            notify_post(CL.configChanged)
        } catch {
            writeError = "Ayar kaydedilemedi. Kurulum betiğini çalıştırdınız mı?"
        }
    }
}

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject var model: LimiterModel
    @ObservedObject var updater = Updater.batarya

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 28, height: 28)
                Text("SvS.Batarya").font(.headline)
                Spacer()
                Toggle("", isOn: Binding(get: { model.config.enabled },
                                         set: { v in model.update { $0.enabled = v } }))
                    .toggleStyle(.switch).labelsHidden()
            }

            if updater.updateAvailable, let v = updater.latest {
                updateBanner(v)
            }

            statusBox

            VStack(alignment: .leading, spacing: 6) {
                Text("Takılıyken güç kaynağı").font(.callout)
                Picker("", selection: Binding(get: { model.config.source },
                                              set: { v in model.update { $0.source = v } })) {
                    Text("Pil").tag(PowerSource.battery)
                    Text("Kablo").tag(PowerSource.cable)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(model.config.source == .battery
                     ? "Mac pilden çalışır; pil %\(model.config.lower)'ye inince %\(model.config.upper)'e şarj edilir."
                     : "Mac kablodan çalışır; pil şarj edilmeden olduğu seviyede bekler. %\(model.config.lower)'ye inince %\(model.config.upper)'e şarj edilir. Pil %\(model.config.upper)'in üstündeyse önce oraya iner. Kablo yetmezse pil takviye eder.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!model.config.enabled)

            VStack(alignment: .leading, spacing: 10) {
                limitRow(title: "Şarjı durdur", value: model.config.upper,
                         range: (model.config.lower + CL.minGap)...CL.upperRange.upperBound) { v in
                    model.update { $0.upper = v }
                }
                limitRow(title: "Yeniden şarj et", value: model.config.lower,
                         range: CL.lowerRange.lowerBound...(model.config.upper - CL.minGap)) { v in
                    model.update { $0.lower = v }
                }
            }
            .disabled(!model.config.enabled)
            .opacity(model.config.enabled ? 1 : 0.5)

            Toggle(isOn: Binding(get: { model.config.keepAwakeLidClosed },
                                 set: { v in model.update { $0.keepAwakeLidClosed = v } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kapak kapalıyken harici ekranı açık tut").font(.callout)
                    Text("Harici ekran bağlıyken kapak kapanınca Mac ve harici ekran uyumaz; böylece şarj aleti açılmadan ekran açık kalır.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!model.config.enabled)

            if let e = model.writeError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption)
            }

            Divider()
            HStack {
                Text("Sürüm \(updater.current)").font(.caption).foregroundStyle(.secondary)
                Button {
                    Task { await updater.check() }
                } label: {
                    if updater.checking { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                }
                .buttonStyle(.borderless)
                .help("Güncellemeleri denetle")
                if !updater.updateAvailable, updater.latest != nil, !updater.checking {
                    Text("güncel").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Çıkış") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 290)
    }

    @ViewBuilder private func updateBanner(_ v: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                Text("Yeni sürüm \(v) var").font(.callout.bold())
                Spacer()
                Button(updater.updating ? "Güncelleniyor…" : "Güncelle") { Task { await updater.update() } }
                    .disabled(updater.updating)
                    .controlSize(.small)
            }
            if let s = updater.status {
                Text(s).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.12)))
    }

    @ViewBuilder private var statusBox: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: model.iconName)
                .font(.title2)
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 3) {
                if let s = model.state, model.daemonRunning {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("%\(s.percent)").font(.title3.monospacedDigit().bold())
                        if let raw = s.rawPercent, abs(raw - Double(s.percent)) >= 0.5 {
                            Text("gerçek %\(String(format: "%.1f", raw))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Text(statusText(s)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    powerGrid(s)
                    if let e = s.error {
                        Text(e).font(.caption).foregroundStyle(.red)
                    }
                } else {
                    Text("Servis çalışmıyor").font(.callout.bold())
                    Text("Kurulum betiğini sudo ile çalıştırın.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
    }

    private var iconColor: Color {
        guard model.daemonRunning, let s = model.state else { return .orange }
        switch s.mode {
        case .off: return .secondary
        case .charging: return .green
        case .holding: return .blue
        case .draining: return .orange
        case .sailing: return .green
        }
    }

    /// Kablo / pil / Mac: gerilim, akım, güç. Pil yöneticisi değerleri ~1 dk'da bir yeniler.
    @ViewBuilder private func powerGrid(_ s: LimiterState) -> some View {
        let p = s.power ?? PowerReadings()
        let num = { (v: Double?, unit: String, digits: Int) -> String in
            guard let v else { return "–" }
            return String(format: "%.\(digits)f \(unit)", v).replacingOccurrences(of: ".", with: ",")
        }
        // Kablodan gelen gücü 60 sn ortalamasından al (anlık değer gecikmeli ve oynak).
        let cableW = s.adapterWatts ?? p.adapterVolts.flatMap { v in p.adapterAmps.map { v * $0 } }
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 2) {
            GridRow {
                Text("Kablo").gridColumnAlignment(.leading)
                Text(num(p.adapterVolts, "V", 1))
                Text(num(p.adapterAmps, "A", 2))
                Text(num(cableW, "W", 1)).bold()
            }
            GridRow {
                Text("Pil").gridColumnAlignment(.leading)
                Text(num(p.batteryVolts, "V", 2))
                Text(num(p.batteryAmps, "A", 2))
                Text(num(p.batteryWatts, "W", 1)).bold()
            }
            GridRow {
                Text("Mac harcıyor").gridColumnAlignment(.leading)
                Text(""); Text("")
                Text(num(s.systemWatts, "W", 1)).bold()
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.top, 4)
        if let r = p.adapterRatedWatts, s.pluggedIn {
            Text("Adaptör: \(Int(r)) W\(p.batteryAmps.map { $0 < -0.05 ? " · pil boşalıyor" : ($0 > 0.05 ? " · pil şarj oluyor" : " · pil beklemede") } ?? "")")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func statusText(_ s: LimiterState) -> String {
        let plug = s.pluggedIn ? "Şarj aleti takılı" : "Şarj aleti takılı değil"
        switch s.mode {
        case .off:
            return "Pasif — Mac normal şekilde şarj olur. \(plug)."
        case .charging:
            return "%\(s.config.upper)'e kadar şarj edilecek. \(plug)."
        case .holding:
            return "Şarj durduruldu. %\(s.config.lower)'ye inince yeniden başlayacak. \(plug)."
        case .draining:
            return "Pil %\(s.config.upper)'e inene kadar pilden çalışılıyor; sonra kablodan çalışacak. \(plug)."
        case .sailing:
            let hold = s.holdLevel ?? s.percent
            return s.pluggedIn
                ? "Kablodan çalışıyor; pil %\(hold)'de bekletiliyor, şarj edilmiyor. %\(s.config.lower)'ye inince %\(s.config.upper)'e şarj edilecek."
                : "Şarj aleti takılı değil; pilden çalışıyor. %\(s.config.lower)'ye inince (takılıysa) %\(s.config.upper)'e şarj edilecek."
        }
    }

    private func limitRow(title: String, value: Int, range: ClosedRange<Int>,
                          set: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("%\(value)").monospacedDigit().bold()
            }
            .font(.callout)
            Slider(value: Binding(get: { Double(value) },
                                  set: { set(Int(($0 / 5).rounded() * 5)) }),
                   in: Double(range.lowerBound)...Double(max(range.upperBound, range.lowerBound + 1)),
                   step: 5)
        }
    }
}
