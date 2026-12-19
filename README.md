<p align="center"><img src="docs/icon.png" width="112" alt="macNTFS"></p>

# macNTFS

macOS menü çubuğundan NTFS disklerini görüntüleyin, Finder’da açın, ayırın ve yeniden bağlayın. Seçtiğiniz tek bir harici NTFS bölümünde otomatik yazma için ayrıca izin verebilirsiniz.

## MacNTFS v1.0 indir

| Mac | Kurulum dosyası |
| --- | --- |
| Apple Silicon (M serisi) | [Apple Silicon · arm64](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0/MacNTFS-v1.0-Apple-Silicon.dmg) |
| Intel veya her iki mimari | [Universal · x86_64 ve arm64](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0/MacNTFS-v1.0-Universal.dmg) |

[SHA-256 dosya özetleri](https://github.com/emrepinarbasi/macNTFS/releases/download/v1.0/MacNTFS-v1.0-SHA256SUMS.txt) · [Kurulum ve test kapsamı](docs/V1.md)

**macOS 15.4 veya üzeri** gerekir. Tek bir paket kurun. Her iki uygulama Developer ID ile imzalandı ve Apple noter biletleri eklendi. DMG imajları ayrıca imzalanmadı. Her iki paket de NTFS-3G, disk sağlık aracı, yazma yardımcısı ve orijinal macFUSE 5.5.0 kurucusunu içerir.

> [!WARNING]
> Yazmadan önce verilerinizi yedekleyin. Harici fiziksel disklerde uçtan uca yazma, Windows bütünlüğü ve Apple Silicon donanımında FSKit henüz doğrulanmadı. Önemli verilerin tek kopyası üzerinde denemeyin.

## Kurulum

1. DMG’yi açıp MacNTFS’e çift tıklayın. Sihirbazda **Bu Mac’e Kur** düğmesine basın ve macOS’un yönetici istemini onaylayın.
2. **İzin Ver ve Devam Et** ile oturum açılışında çalışmasını sağlayın. İstenirse Giriş Öğeleri ve Uzantılar’da MacNTFS’i etkinleştirin.
3. Gerekliyse macFUSE kurulumunu Yükleyici’de tamamlayın. Sistem ayarlarında ilgili sürücüye veya dosya sistemi uzantısına izin verin. macOS yeniden başlatma isteyebilir.
4. Yazma hizmetini etkinleştirin. Sihirbaz izinleri ve hizmet yanıtını doğruladıktan sonra **Bitir** seçeneğini gösterir.
5. Harici diske yazmak için salt okunur bağlı NTFS bölümünün adını ve kapasitesini kontrol edin. **Bu diske izin ver** seçeneğini onaylayın. Yeni seçim önceki iznin yerini alır.

**Diski Çıkar** yalnızca seçili bölümü ayırır. **Diski Bağla** önce salt okunur erişim sağlar. Bağlı tüm bölümleriyle bir harici aygıtı çıkarmak için kartın diğer seçenekler menüsünü kullanın.

## Kaynaktan derleme

Xcode ve Python 3 bulunan bir Mac’te proje klasöründen çalıştırın. İlk komut macFUSE’un resmî imajını indirir, özetini ve imzasını doğrular. Önceden indirilen özgün imajın yolunu da komuta verebilirsiniz.

~~~sh
bash scripts/prepare-macfuse.sh
python3 scripts/build-engine.py
python3 scripts/verify-local.py
bash scripts/build-apple-silicon.sh
~~~

Yerel geliştirme derlemesi ayrıcalıklı yazma hizmetini etkinleştirmez. [Paketleme adımları](scripts/dmg/README.md) ayrı Developer ID ve noter onayı gerektirir.

## Lisanslar

Özgün Swift kaynakları [MIT](LICENSE) kapsamındadır. NTFS-3G, motor kaynakları ve bağımlılıkların kendi koşulları geçerlidir. [Üçüncü taraf bildirimleri](THIRD_PARTY_NOTICES.md) ve [macFUSE lisansını](Resources/Components/macFUSE-License.rtf) inceleyin. macFUSE içeren dağıtım paketleri kişisel, ticari olmayan kullanım için hazırlanmıştır.
