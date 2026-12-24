# MacNTFS v1.0.1 DMG üretimi

Buradaki betik, Xcode’dan Developer ID imzalı ve noter bileti eklenmiş uygulamayı girdi olarak alır. İmaj içinde yalnızca uygulama ve gizli Finder görünüm dosyaları yer alır. Her iki uygulama macFUSE 5.5.0’ın orijinal imajını ve lisansını Resources/Components içinde taşır. Bu paketler kişisel, ticari olmayan kullanım içindir. Yerel aygıtlara özel hizmetler dağıtılmaz. Betik yeni sertifika oluşturmaz, Apple’a dosya göndermez ve DMG’yi ayrıca imzalamaz.

## Derleme

Kaynak deposunda önce README’deki macFUSE ve motor hazırlama komutlarını çalıştırın. Universal derleme için proje kökünde **python3 scripts/verify-local.py** komutunu çalıştırın. Apple Silicon için **bash scripts/build-apple-silicon.sh** kullanın. Ayrı bir çıktı dizini gerekiyorsa **MACNTFS_ARM_BUILD** ile ayarlayın. Yalnızca Apple Silicon sürümünde dört çalıştırılabilir dosyanın tümü arm64 olmalıdır. Yayın için her iki ad hoc uygulamada imza öncesinde **bash scripts/strip-release.sh "$APP_PATH"** ile yerel derleme yollarını ayıklayın. Her iki uygulamayı kendi Xcode arşivinden ayrı ayrı imzalatıp noter bileti eklenmiş sürümü dışa aktarın.

## Görseller

Uygulama simgesi depoda hazırdır. Tasarımı değiştirdiğinizde imzalamadan önce aşağıdaki komutlarla yeniden üretin. Menü çubuğu kendi vektör çizimini kullanır.

~~~sh
dir="$(mktemp -d)"
mkdir "$dir/MacNTFS.iconset"
swiftc -warnings-as-errors scripts/render-brand.swift Sources/App/BrandIcon.swift -o "$dir/render"
"$dir/render" "$dir"
iconutil -c icns "$dir/MacNTFS.iconset" -o "$dir/MacNTFS.icns"
cp "$dir/MacNTFS.icns" Resources/MacNTFS.icns
~~~

## İmaj

Mac üzerinde normal kullanıcı olarak çalıştırın. İki paket için farklı giriş konumları gereklidir. İmzalı uygulamanın içeriği değişirse yeniden imza ve noter doğrulaması gerekir.

~~~sh
dir="$(mktemp -d)"
python3 -m pip install --only-binary=:all: --no-deps --target "$dir" ds_store==1.3.1 mac_alias==2.2.2
PYTHONPATH="$dir" python3 -B scripts/dmg/build.py "$UNIVERSAL_APP" MacNTFS-v1.0.1-Universal.dmg Universal
PYTHONPATH="$dir" python3 -B scripts/dmg/build.py "$ARM64_APP" MacNTFS-v1.0.1-Apple-Silicon.dmg "Apple Silicon"
~~~

Betik salt okunur UDZO imajının bütünlüğünü kontrol eder, onu tekrar bağlar, kaynakla karşılaştırır ve içindeki uygulamanın mimarisini, imzasını, biletini, simgesini ve Finder yerleşimini denetler. Mevcut DMG’nin üzerine yazmaz.
