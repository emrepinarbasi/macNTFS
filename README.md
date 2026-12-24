<p align="center"><img src="docs/icon.png" width="112" alt="macNTFS"></p>

# macNTFS

macOS menü çubuğundan NTFS disklerini görüntüleyin, Finder’da açın, ayırın ve yeniden bağlayın. Seçtiğiniz tek bir harici NTFS bölümünde otomatik yazma için ayrıca izin verebilirsiniz.

## MacNTFS v1.0.1 indir

| Mac | Kurulum dosyası |
| --- | --- |
| Apple Silicon · macOS 15.4 ve üzeri | [Apple Silicon · arm64](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0.1/MacNTFS-v1.0.1-Apple-Silicon.dmg) |
| Intel veya her iki mimari · macOS 15.4 ve üzeri | [Universal · x86_64 ve arm64](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0.1/MacNTFS-v1.0.1-Universal.dmg) |
| Eski Intel Mac · macOS 10.15–15 | [Catalina · x86_64 · ön sürüm](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0.1-Catalina/MacNTFS-v1.0.1-Catalina.dmg) |

**Tek bir paket kurun.** macOS 15.4 ve üzerindeki Intel Mac’lerde Universal sürümü tercih edin. Catalina paketi macFUSE 4.10.2 ile, diğer iki paket macFUSE 5.5.0 ile gelir. Her paket NTFS-3G, sağlık aracı ve yazma hizmetini içerir. Uygulamalar Developer ID ile imzalandı ve Apple noter biletleri eklendi. DMG’ler ayrıca imzalanmadı.

- **Catalina** için [kurulum ve derleme](Catalina/README.md) · [SHA-256](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0.1-Catalina/MacNTFS-v1.0.1-Catalina-SHA256SUMS.txt)
- **Universal ve Apple Silicon** için [kurulum ve test kapsamı](docs/V1.md) · [SHA-256](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0.1/MacNTFS-v1.0.1-SHA256SUMS.txt)

## Açılışta macFUSE

**Intel ve Catalina** sürümlerinde ilk kurulumu yaparken **Başlangıç görevini kur** seçeneğini yönetici olarak bir kez onaylayın. Intel macOS 15’te ve Catalina paketinde sistem görevi sürücüyü oturumdan önce hazırlamayı dener. Normal kullanıcı olarak bir kez çalışıp kapanır. Disk bağlamaz ve yazma izni vermez.

**Apple Silicon ve FSKit kullanan Mac’lerde** macFUSE (local) uzantısına ilk kurulumda izin verin. macOS oturum açarken uygulama uzantının hazır olmasını bekler. Bu bilgisayarlara Intel için tasarlanan başlangıç görevi kurulmaz.

İzin kaldırılırsa, sürücü değişirse veya macOS yüklemeyi engellerse onay yeniden gerekebilir. Otomatik yazma yalnızca ayrıca izin verdiğiniz harici bölüm için çalışır.

Yeni DMG’ler ilk kurulum içindir. Eski korumalı kurulumun üzerine otomatik olarak yazılmaz. [Önceki ana sürüm](https://github.com/emrepinarbasi/macNTFS/releases/tag/v1.0) · [Önceki Catalina sürümü](https://github.com/emrepinarbasi/macNTFS/releases/tag/v1.0-Catalina)

> [!WARNING]
> Catalina sürümü Intel macOS 15.7.9 üzerinde derlendi ve test edildi. Gerçek Catalina donanımında henüz denenmedi. Yazmadan önce verilerinizi yedekleyin. Harici fiziksel disklerde uçtan uca yazma, Windows bütünlüğü ve Apple Silicon donanımında FSKit henüz doğrulanmadı. Önemli verilerin tek kopyası üzerinde denemeyin.

## Universal ve Apple Silicon kurulumu

1. DMG’yi açıp MacNTFS’e çift tıklayın. Sihirbazda **Bu Mac’e Kur** düğmesine basın ve macOS’un yönetici istemini onaylayın.
2. **İzin Ver ve Devam Et** ile oturum açılışında çalışmasını sağlayın. İstenirse Giriş Öğeleri ve Uzantılar’da MacNTFS’i etkinleştirin.
3. Gerekliyse macFUSE kurulumunu Yükleyici’de tamamlayın. Sistem ayarlarında ilgili sürücüye veya dosya sistemi uzantısına izin verin. macOS yeniden başlatma isteyebilir.
4. Intel’de istenirse başlangıç görevini onaylayın. Yazma hizmetini etkinleştirin. Sihirbaz izinleri ve hizmet yanıtını doğruladıktan sonra **Bitir** seçeneğini gösterir.
5. Harici diske yazmak için salt okunur bağlı NTFS bölümünün adını ve kapasitesini kontrol edin. **Bu diske izin ver** seçeneğini onaylayın. Yeni seçim önceki iznin yerini alır.

**Diski Çıkar** yalnızca seçili bölümü ayırır. **Diski Bağla** önce salt okunur erişim sağlar. Bağlı tüm bölümleriyle bir harici aygıtı çıkarmak için kartın diğer seçenekler menüsünü kullanın.

## Universal ve Apple Silicon derleme

Xcode ve Python 3 bulunan bir Mac’te proje klasöründen çalıştırın. İlk komut macFUSE’un resmî imajını indirir, özetini ve imzasını doğrular. Önceden indirilen özgün imajın yolunu da komuta verebilirsiniz.

~~~sh
bash scripts/prepare-macfuse.sh
python3 scripts/build-engine.py
python3 scripts/verify-local.py
python3 scripts/test-boot.py
bash scripts/build-apple-silicon.sh
~~~

Yerel geliştirme derlemesi ayrıcalıklı yazma hizmetini etkinleştirmez. [Paketleme adımları](scripts/dmg/README.md) ayrı Developer ID ve noter onayı gerektirir.

## Lisanslar

Özgün Swift kaynakları [MIT](LICENSE) kapsamındadır. NTFS-3G, motor kaynakları ve bağımlılıkların kendi koşulları geçerlidir. [Üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md) ile [macFUSE 5.5.0](Resources/Components/macFUSE-License.rtf) ve [4.10.2](Catalina/macFUSE-License.rtf) lisanslarını inceleyin. macFUSE içeren dağıtım paketleri kişisel, ticari olmayan kullanım için hazırlanmıştır.
