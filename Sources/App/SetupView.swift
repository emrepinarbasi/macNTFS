import SwiftUI
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

struct SetupView: View {
    @ObservedObject var model: AppModel
    private func t(_ tr: String, _ en: String) -> String { model.text(tr, en) }
    private var content: (String, String, String?) {
        switch model.setup {
        case .protectedInstall:
            if FileManager.default.fileExists(atPath: WriteSetup.installedPath) {
                return (t("MacNTFS zaten kurulu", "MacNTFS is installed"),
                        t("Mevcut kopyayı açarak izinleri kontrol edin. Dosyalarınızın üzerine yazılmayacak.",
                          "Continue in the installed copy to check permissions. Existing files will be preserved."),
                        t("Kurulu Uygulamayı Aç", "Open Installed App"))
            }
            return (t("Yönetici onayı gerekli", "Administrator approval required"),
                    t("MacNTFS, NTFS-3G ve sağlık aracı bu Mac’e kurulacak. Sonraki adımlarda oturum açma, macFUSE ve yazma hizmeti izinleri istenecek. Onay vermeden sonraki adıma geçilmez.",
                      "Install MacNTFS, NTFS-3G and the health tool. Launch at login, macFUSE and the write service each require your approval before setup can continue."),
                    t("Bu Mac’e Kur", "Install on This Mac"))
        case .loginRegistration:
            return (t("Her oturum açılışında çalıştır", "Launch at every login"),
                    t("İzin verdiğinizde MacNTFS, bu kullanıcı oturum açtığında menü çubuğunda çalışır. Yeniden başlatma gerekirse kurulum kaldığı yerden devam eder.",
                      "Allow MacNTFS to open in the menu bar when you sign in. Setup will resume after a restart."),
                    t("İzin Ver ve Devam Et", "Allow and Continue"))
        case .loginApproval:
            return (t("Oturum açma izni bekleniyor", "Waiting for login approval"),
                    t("Giriş Öğeleri ve Uzantılar’da MacNTFS’i Oturum Açıldığında Aç listesinde etkinleştirin.",
                      "Enable MacNTFS under Open at Login in Login Items & Extensions."),t("Giriş Öğelerini Aç", "Open Login Items"))
        case .driverMissing, .driverMismatch:
            return (t("macFUSE 5.5.0 gerekli", "macFUSE 5.5.0 required"),
                    t("Paketle gelen imzalı macFUSE kurucusunu açın. Lisansı inceleyip macOS Yükleyici’de kurulumu onaylayın. Başka bir sürüm yüklüyse değişiklik diğer uygulamaları da etkileyebilir.",
                      "Open the bundled signed installer. Review the license and approve installation in macOS Installer. Replacing another version may affect other apps."),
                    t("macFUSE’u Kur", "Install macFUSE"))
        case .bootRegistration:
            return (t("macFUSE’u açılışta hazırla", "Prepare macFUSE at startup"),
                    t("Bir kez yönetici onayı verin. Her açılışta sistem görevi onaylı sürücüyü normal kullanıcı yetkileriyle yükler ve kapanır. Disk erişim izinleri değişmez.",
                      "Approve once as administrator. A one-shot startup job loads the approved driver as a regular user. Drive permissions stay unchanged."),
                    t("Başlangıç görevini kur", "Install startup job"))
        case .vfsApproval:
            return (t("Sürücü onayı gerekli", "Allow the system driver"),
                    t("Yalnızca Benjamin Fleischer’ın macFUSE sürücüsüne izin verin. İstenirse Gizlilik ve Güvenlik’te onaylayıp Mac’i yeniden başlatın.",
                      "Allow only Benjamin Fleischer’s macFUSE driver. If prompted, approve it in Privacy & Security and restart your Mac."),
                    t("Sürücüyü Yükle", "Load Driver"))
        case .fsKitApproval:
            return (t("Dosya sistemi izni gerekli", "Allow the file system extension"),
                    t("Giriş Öğeleri ve Uzantılar → Dosya Sistemleri’nde macFUSE (local) seçeneğini açın. macOS uzantıyı doğruladığında kurulum devam eder.",
                      "Enable macFUSE (local) in Login Items & Extensions → File Systems. Setup waits for macOS to confirm activation."),
                    t("Uzantıları Aç", "Open Extensions"))
        case .authorizeHelper:
            return (t("Yazma hizmetine izin verin", "Allow the write service"),
                    t("MacNTFS, yönetici yetkisiyle çalışan arka plan hizmetini kaydedecek. Harici diske yazmak için ayrıca o diski seçip izin vermeniz gerekir.",
                      "Register the privileged background service. External drive writing requires separate approval for the selected drive."),
                    t("Hizmeti Etkinleştir", "Enable Service"))
        case .approveHelper:
            return (t("Arka plan izni bekleniyor", "Waiting for background permission"),
                    t("Giriş Öğeleri ve Uzantılar’da MacNTFS’in arka planda çalışmasına izin verin.",
                      "Allow MacNTFS to run in the background in Login Items & Extensions."), t("Giriş Öğelerini Aç", "Open Login Items"))
        case .unsupported:
            return (t("Sistem uyumsuz", "Unsupported system"), t("macOS 15.4 veya daha yenisi gerekir.", "Requires macOS 15.4 or later."), nil)
        case .signingRequired, .missingComponents:
            return (t("Paket doğrulanamadı", "Cannot verify package"), t("İmzalı ve eksiksiz MacNTFS paketini açın.", "Open a complete, signed MacNTFS package."), nil)
        case .checking:
            return (t("Denetleniyor…", "Checking…"),t("Sistem izinleri doğrulanıyor.", "Checking system permissions."),nil)
        case .blocked:
            return (t("Hizmet doğrulanamadı", "Cannot verify service"),model.failureText(model.backendFailure ?? .backendUnavailable),nil)
        case .ready, .validationRequired:
            return (t("Kurulum tamamlandı", "Setup complete"),
                    t("MacNTFS’i menü çubuğundaki disk simgesinden açın. Harici disk için önce yedek alın ve yalnızca seçtiğiniz NTFS bölümüne yazma izni verin.",
                      "Use the menu bar disk icon. Back up first, then allow writing only for your chosen external NTFS partition."),nil)
        }
    }
    var body: some View {
        let item = content
        VStack(alignment:.leading, spacing: 9) {
            Text(item.0).font(.headline)
            Text(item.1).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let note = model.setupMessage { Text(note).font(.callout).fixedSize(horizontal:false,vertical:true) }
            if model.configuring {
                ProgressView().controlSize(.small)
            } else if let title = item.2 {
                HStack {
                    Button(title) { model.configure() }.buttonStyle(.borderedProminent)
                    if model.setup == .vfsApproval {
                        Button(t("Gizlilik ve Güvenlik", "Privacy & Security")) { model.openSecuritySettings() }
                    }
                }
            }
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.accentColor.opacity(0.07),in: RoundedRectangle(cornerRadius:12))
    }
}
