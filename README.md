# SvS.Batarya

Apple Silicon MacBook'lar için menü çubuğunda çalışan **şarj sınırlayıcı** (AlDente benzeri). Pilin sürekli %100'de beklemesini önleyerek ömrünü uzatmayı amaçlar.

> ⚠️ Bu uygulama SMC'ye (Sistem Yönetim Denetleyicisi) ve macOS'un güç ayarlarına root yetkisiyle yazar. Yalnızca macOS 27 / M4 Pro üzerinde denenmiştir. Kullanım sorumluluğu size aittir.

## Ne yapar?

Menü çubuğundaki simgeden açılan panelden açılıp kapatılır; iki çalışma biçimi vardır:

| | **Pil** | **Kablo** (deneysel) |
|---|---|---|
| Takılıyken güç | Üst limitte şarj aleti kesilir, Mac pilden çalışır | Mac kablodan çalışır, pil olduğu seviyede bekler (şarj edilmez) |
| Döngü | Pil alt limite (ör. %20) inince üst limite (ör. %80) kadar şarj edilir | Pil üst limitin üstündeyse bir kez oraya iner; alt limite inince üst limite kadar şarj edilir |
| Kablo yetmezse | — | Pil kendiliğinden takviye eder |

Ayrıca:
- Panelde kablo ve pilin anlık **gerilim / akım / gücü** ile Mac'in harcadığı güç gösterilir.
- macOS'un yuvarladığı yüzdenin yanında pilin **gerçek doluluğu** gösterilir (macOS ~%95 üstünü %100 gösterir).
- **Kapak kapalı + harici ekran:** Şarj aleti kesikken macOS kendini pilde sanıp kapak kapanınca uyur ve harici ekranı kapatır. Uygulama bu durumda uykuyu ve ekran uykusunu engeller; ekran yine de uyursa geri dönüşte şarj aletini birkaç saniye açıp ekranı uyandırır.
- **Bekçi:** Şarj durdurulmuşken adaptörden güç gelmeye devam ederse ayarı yeniden uygular.
- Uygulama pasife alınınca şarj aleti ve macOS şarj sınırı normale döner; servis durursa şarj aleti açılır (macOS sınırı kaldırma betiği kaldırana kadar kalır).

## Nasıl çalışır?

- **`svsbataryad`** — root olarak çalışan LaunchDaemon. Pil durumunu izler ve:
  - SMC `CHIE` anahtarıyla şarj aletini keser/açar (`0x08` = kesik). macOS 27'de şarjı durdurup prizde tutan eski anahtarlar (`CHTE`, `CH0B`, `CH0C`) kilitlidir; `CHIE` kilitli değildir.
  - macOS'un kendi şarj sınırını (Sistem Ayarları › Pil › Şarj sınırı) ayarlar: normalde üst limit (uykuda bile limitin üstüne şarj olmaz), Kablo modunda beklerken pilin o anki seviyesi (şarj olmaz). macOS bu sınırı yalnızca şarj aleti açıkken tutar.
  - Gerekirse `pmset disablesleep` ve ekran uykusu engeli uygular.
- **`SvS.Batarya.app`** — SwiftUI menü çubuğu uygulaması. Ayarları `/Library/Application Support/SvS.Batarya/config.json`'a yazar; servisle Darwin bildirimleriyle haberleşir.
- **`smcctl`** — SMC anahtarı okuma/yazma için küçük komut satırı aracı (`smcctl CHIE`, `sudo smcctl CHIE 00`).

## Güncellemeler

Uygulama açılışta ve 6 saatte bir bu depodaki `Resources/Info.plist` sürümüne bakar. Daha yeni bir sürüm varsa bir uyarı penceresi açılır ve panelin üstünde *Yeni sürüm … var — Güncelle* şeridi görünür. **Güncelle** kaynak kodu indirir, bu Mac'te derler ve kurulum betiğini çalıştırır (macOS yönetici parolasını sorar). Panelin altındaki ↻ düğmesiyle elle de denetlenebilir.

## Gereksinimler

- Apple Silicon MacBook, macOS 13 veya üstü (macOS 27'de denendi)
- Xcode Komut Satırı Araçları (`xcode-select --install`)
- Aynı işi yapan başka bir uygulama (AlDente, battery.app vb.) **çalışmamalı** — birbirlerinin ayarını ezerler.

## Kurulum

```bash
git clone https://github.com/BibsDev/SvS.Batarya.git
cd SvS.Batarya
sudo Scripts/install.sh
```

Betik derler, servisi ve uygulamayı kurar, uygulamayı oturum açılışında başlatır. Kayıt: `/Library/Logs/SvS.Batarya.log`.

## Kaldırma

```bash
sudo Scripts/uninstall.sh
```

Şarj aletini, macOS şarj sınırını ve uyku ayarını normale döndürüp tüm dosyaları siler.

## Tanı betikleri

| Betik | İş |
|---|---|
| `Scripts/test_chie.sh` | `CHIE` ile şarj aletinin kesilip açılabildiğini dener |
| `Scripts/diag_chie.sh` | Servisi duraklatıp şarj aletini aç/kapa yaparak ölçüm alır |
| `Scripts/test_mcl.sh` | macOS'un kendi şarj sınırının programla ayarlanabildiğini dener |

Not: Pil yöneticisi akım/güç değerlerini yaklaşık **60 saniyede bir** günceller; kısa aralıklı ölçümler eski veri gösterebilir.
