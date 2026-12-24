# MacNTFS v1.0.1 Catalina · Intel

Bu ayrı sürüm macOS Catalina 10.15 ile Sequoia 15 arasındaki Intel Mac’leri hedefler. Apple Silicon ve daha yeni macOS sürümleri için [ana sürüme](../README.md) bakın. Bu dizindeki derleme, ana uygulamanın ve yardımcısının üzerine yazmaz. Bir diski iki yazma hizmetinde birden seçmeyin.

## Kapsam

- Türkçe AppKit menüsü NTFS bölümlerini listeler. Finder’da açma, normal ayırma ve salt okunur bağlama sunar.
- Kurulum, korumalı uygulama kopyasını, kullanıcı oturumunda çalışmayı, macFUSE sürücüsünü ve yazma hizmetini doğrular. Kullanıcı izinleri tamamlanmadan yazma seçeneği açılmaz.
- Kişisel, ticari olmayan kullanım için [macFUSE 4.10.2](https://macfuse.github.io/2025/04/01/macfuse-4.10.2.html) kurucusu ve [lisansı](macFUSE-License.rtf) dahildir. Uyumlu sistemde zaten kurulu macFUSE 5.5.0 doğrulanabilir. Kurucu mevcut bir sürücüyü otomatik olarak değiştirmez.
- Onaylı sürücü için **Başlangıç görevini kur** seçeneğini bir kez onaylayın. macOS her açılışta bu görevi normal kullanıcı yetkileriyle çalıştırır. Sürücü yüklüyse görev hemen kapanır. Sistem izni kaldırılırsa veya sürücü değişirse yeniden onay gerekebilir.
- Disk seçimi ve sürücü izni ayrıdır. Otomatik yazma başlangıçta kapalıdır. Yalnızca yönetici onayı verilen harici NTFS bölümü ve aktif kullanıcı için çalışır. Dahili disk, başlangıç diski, çakışan kimlik, kullanımdaki bölüm veya başarısız sağlık kontrolünde yazma reddedilir. Hata durumunda hizmet salt okunur bağlantıyı geri getirmeyi dener.
- Hizmet NTFS motorunu kullanıcı yetkileriyle çalıştırır. Motorun kaynak kodu ve lisansı uygulamadaki **Contents/Resources/Engine/CorrespondingSource** klasöründedir.

## Test durumu

Intel macOS 15.7.9 üzerinde macOS 10.15 hedefiyle derlendi. Ortak kodun 169 testi, 50 Catalina kontrolü, 15 başlangıç kontrolü, 9 NTFS imaj testi ve 3 C regresyon testi geçti. Bunlar gerçek bir Catalina Mac’te kurulum, yeniden başlatma, Finder ile fiziksel disk yazma ve Windows bütünlük testlerinin yerini tutmaz. Yazmayı denemeden önce güncel bir yedek alın ve önce yedekli bir deneme diski kullanın.

## Kurulum

Dağıtım için Developer ID ile imzalanmış, Apple noter bileti eklenmiş uygulama gerekir. DMG’yi açıp MacNTFS’e çift tıklayın. **Bu Mac’e Kur** ile başlayın ve oturum açma iznini onaylayın. macFUSE gerekiyorsa kurucuyu tamamlayın. Sistem isterse Güvenlik ve Gizlilik’te Benjamin Fleischer’ın sistem yazılımını onaylayın. Yeniden başlatma istenirse dosyalarınızı kaydedin. Menü çubuğundan kuruluma dönüp sürücü, başlangıç görevi ve yazma hizmeti doğrulamalarını tamamlayın. İzin vermediğiniz aşamayı daha sonra sürdürebilirsiniz.

## Geliştirici derlemesi

Intel bir derleme Mac’i, Xcode komut satırı araçları ve Python 3 gerekir. Depo kökünde çalıştırın.

~~~sh
bash Catalina/build.sh
~~~

Kurucu imajı yerelde mevcutsa yolunu ilk argüman olarak verebilirsiniz. Betik farklı bir derleme klasöründe çalışır. Sürücü kurmaz, fiziksel disk bağlamaz ve dosyaları Apple’a göndermez. Ortak kaynakların kopyalarına **legacy.patch** uygulanır. NTFS-3G için x86_64 hedefi ve bağımsız FUSE bağlantı tanımı kullanılır. **swift test** komutu ana projenin ortak testlerini ayrıca çalıştırır.

Yerel imzalı çıktı test amaçlıdır. Uygulama ve hizmet güvenlik kontrolleri dağıtım imzası gerektirir. Xcode arşivi imzalanıp noter bileti eklendikten sonra aşağıdaki komutla DMG üretilebilir. Projenin [DMG araçları](../scripts/dmg/README.md) ve ds_store 1.3.1 ile mac_alias 2.2.2 gerekir. Paketleme betiği projenin dağıtım kimliğini denetler.

~~~sh
python3 Catalina/dmg.py /path/to/Approved/MacNTFS.app MacNTFS-v1.0.1-Catalina.dmg
~~~
