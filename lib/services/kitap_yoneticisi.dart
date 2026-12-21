import 'package:flutter/foundation.dart';

import '../data/ornek_listeler.dart';
import '../models/kitap_model.dart';
import 'api_servisi.dart';
import 'favori_yoneticisi.dart';
import 'raf_yoneticisi.dart';

// Uygulamadaki tüm kitap listelerini tutan yönetici.
// Kitaplar veritabanından (web API'si) gelir; admin panelinden eklenen,
// düzenlenen ve silinen kitaplar da veritabanına kaydedilir.
// Listeler (ana sayfadaki gruplar) ise sadece bellekte tutulur:
// uygulama kapanınca örnek listelere ve kategorilere döner.
class KitapYoneticisi extends ChangeNotifier {
  KitapYoneticisi._()
    : _listeler = anaSayfaListeleri
          .map(
            (l) => KitapListesiModel(
              baslik: l.baslik,
              kitaplar: List.of(l.kitaplar),
            ),
          )
          .toList();

  static final KitapYoneticisi instance = KitapYoneticisi._();

  final List<KitapListesiModel> _listeler;

  List<KitapListesiModel> get listeler => List.unmodifiable(_listeler);

  String _anahtar(KitapModel k) => '${k.baslik}|${k.yazar}';

  // Birden fazla listede olan kitaplar tek sayılır
  List<KitapModel> get tumKitaplar {
    final Map<String, KitapModel> benzersiz = {};
    for (final liste in _listeler) {
      for (final kitap in liste.kitaplar) {
        benzersiz[_anahtar(kitap)] = kitap;
      }
    }
    return benzersiz.values.toList();
  }

  List<KitapModel> ara(String sorgu) {
    final s = sorgu.toLowerCase().trim();
    if (s.isEmpty) return [];
    return tumKitaplar
        .where(
          (k) =>
              k.baslik.toLowerCase().contains(s) ||
              k.yazar.toLowerCase().contains(s) ||
              k.tur.toLowerCase().contains(s),
        )
        .toList();
  }

  // ---------------- VERİTABANINDAN YÜKLEME ----------------

  bool _apiYuklendi = false;

  // Veritabanındaki kategorilerden oluşturulan listelerin başlıkları.
  // Yenilemede sadece bu listelere kitap eklenir; elle açılan listelere dokunulmaz.
  final Set<String> _kategoriListeleri = {};

  // Web API'sinden kitapları çeker ve kategorilerine göre
  // elle eklenen listelerin ALTINA yeni listeler olarak ekler.
  // Elle eklenen listelere dokunmaz. Web kapalıysa sessizce geçer.
  // Uygulama açılırken bir kez çağrılır.
  Future<void> apidenYukle() async {
    if (_apiYuklendi) return;
    try {
      await _veritabanindanGuncelle();
    } catch (e) {
      debugPrint('Veritabanından kitaplar alınamadı: $e');
    }
  }

  // Ana sayfa aşağı çekilince: webde eklenen kitapları getirir, silinenleri
  // kaldırır. Bellekteki listeler (elle açılan, adı değiştirilen) korunur.
  // Web'e ulaşılamazsa hata fırlatır (ekranda mesaj gösterilsin diye).
  Future<void> yenile() => _veritabanindanGuncelle();

  Future<void> _veritabanindanGuncelle() async {
    final kitaplar = await ApiServisi.kitaplariGetir();

    // Webden gelen kitaplar, anahtarına (başlık|yazar) göre
    final webKitaplari = {for (final k in kitaplar) _anahtar(k): k};
    final webIdleri = {for (final k in kitaplar) k.id};

    // Örnek listelerdeki kitaplardan, daha önce veritabanında olmadığı için
    // gizlenen ama artık eklenmiş olanları eski yerlerine geri koy
    for (final ornek in anaSayfaListeleri) {
      final liste = _listeler
          .where((l) => l.baslik == ornek.baslik)
          .firstOrNull;
      if (liste == null) continue;
      for (var i = 0; i < ornek.kitaplar.length; i++) {
        final kitap = ornek.kitaplar[i];
        if (!webKitaplari.containsKey(_anahtar(kitap))) continue;
        if (liste.kitaplar.any((k) => _anahtar(k) == _anahtar(kitap))) {
          continue;
        }
        liste.kitaplar.insert(i.clamp(0, liste.kitaplar.length), kitap);
      }
    }

    // Webde silinmiş kitaplar (başka biri silmiş olabilir) listelerden çıksın
    for (final liste in _listeler) {
      liste.kitaplar.removeWhere(
        (k) => k.id != null && !webIdleri.contains(k.id),
      );
    }

    // Kategori listelerindeki kitaplar webdeki güncel haliyle gösterilsin
    // (ör. açıklaması sonradan eklenen kitaplar)
    final webIdIle = {for (final k in kitaplar) k.id: k};
    for (final liste in _listeler) {
      if (!_kategoriListeleri.contains(liste.baslik)) continue;
      for (var i = 0; i < liste.kitaplar.length; i++) {
        final guncel = webIdIle[liste.kitaplar[i].id];
        if (guncel != null) liste.kitaplar[i] = guncel;
      }
    }

    // Elle eklenen listelerde olup veritabanında da bulunan kitaplara
    // veritabanı numarasını (id) ver: numarasız kitap rafa/favoriye
    // eklenince webe kaydedilemiyordu. Kapak ve açıklama aynı kalır.
    for (final liste in _listeler) {
      // Admin panelinden veritabanından silinmiş örnek kitaplar görünmesin
      liste.kitaplar.removeWhere(
        (k) => k.id == null && !webKitaplari.containsKey(_anahtar(k)),
      );
      for (var i = 0; i < liste.kitaplar.length; i++) {
        final yerel = liste.kitaplar[i];
        final web = webKitaplari[_anahtar(yerel)];
        if (yerel.id != null || web == null) continue;
        liste.kitaplar[i] = KitapModel(
          id: web.id,
          baslik: yerel.baslik,
          yazar: yerel.yazar,
          resimYolu: yerel.resimYolu.isNotEmpty
              ? yerel.resimYolu
              : web.resimYolu,
          aciklama: yerel.aciklama.isNotEmpty ? yerel.aciklama : web.aciklama,
          tur: yerel.tur.isNotEmpty ? yerel.tur : web.tur,
        );
      }
    }

    // Elle eklenen listelerde zaten olan kitabı ikinci kez gösterme
    final mevcut = tumKitaplar.map(_anahtar).toSet();

    final Map<String, List<KitapModel>> kategoriler = {};
    for (final kitap in kitaplar) {
      if (mevcut.contains(_anahtar(kitap))) continue;
      final kategori = kitap.tur.isEmpty ? 'Other' : kitap.tur;
      kategoriler.putIfAbsent(kategori, () => []).add(kitap);
    }

    kategoriler.forEach((kategori, liste) {
      // Bu kategorinin listesi daha önce oluşturulduysa yeni kitapları ona ekle
      final varOlan = _listeler
          .where(
            (l) =>
                l.baslik == kategori && _kategoriListeleri.contains(kategori),
          )
          .firstOrNull;
      if (varOlan != null) {
        varOlan.kitaplar.addAll(liste);
      } else {
        _listeler.add(KitapListesiModel(baslik: kategori, kitaplar: liste));
        _kategoriListeleri.add(kategori);
      }
    });

    _apiYuklendi = true;
    notifyListeners();
  }

  // ---------------- KİTAP İŞLEMLERİ (admin) ----------------
  // Kitaplar web API'si üzerinden veritabanına kaydedilir; listeler ise
  // sadece uygulamada (bellekte) tutulur. Hata olursa ApiHatasi fırlatılır.

  // Yeni kitabı veritabanına ekler, sonra seçilen listeye koyar
  Future<void> kitapEkle(int listeIndex, Map<String, dynamic> bilgi) async {
    final kitap = await ApiServisi.kitapEkle(bilgi);
    _listeler[listeIndex].kitaplar.add(kitap);
    notifyListeners();
  }

  // Kitabı düzenler. Formda değiştirilmeyen alanlar için webdeki mevcut
  // değer gönderilir: uygulamadaki kapak (assets/...) ve açıklama webdekinden
  // farklı olabilir, yayın yılı da formda yok.
  Future<void> kitapGuncelle({
    required int eskiListeIndex,
    required int kitapIndex,
    required int yeniListeIndex,
    required KitapModel yeniHali,
  }) async {
    final eski = _listeler[eskiListeIndex].kitaplar[kitapIndex];
    final id = eski.id;

    KitapModel sonuc;
    if (id == null) {
      // Veritabanında olmayan kitap: sadece uygulamada değişir
      sonuc = yeniHali;
    } else {
      final web = await ApiServisi.kitapBilgisiGetir(id);
      String sec(String yeni, String eskiDeger, Object? webDeger) =>
          yeni == eskiDeger ? (webDeger as String? ?? '') : yeni;

      final guncel = await ApiServisi.kitapGuncelle(id, {
        'title': sec(yeniHali.baslik, eski.baslik, web['title']),
        'author': sec(yeniHali.yazar, eski.yazar, web['author']),
        'description': sec(
          yeniHali.aciklama,
          eski.aciklama,
          web['description'],
        ),
        'coverImageUrl': sec(
          yeniHali.resimYolu,
          eski.resimYolu,
          web['coverImageUrl'],
        ),
        'category': _kategori(sec(yeniHali.tur, eski.tur, web['category'])),
        'publishYear': web['publishYear'],
      });

      // Değişmeyen kapak/açıklama/tür uygulamadaki haliyle kalsın
      sonuc = KitapModel(
        id: id,
        baslik: guncel.baslik,
        yazar: guncel.yazar,
        resimYolu: yeniHali.resimYolu == eski.resimYolu
            ? eski.resimYolu
            : guncel.resimYolu,
        aciklama: yeniHali.aciklama == eski.aciklama
            ? eski.aciklama
            : guncel.aciklama,
        tur: yeniHali.tur == eski.tur ? eski.tur : guncel.tur,
      );
    }

    // Beklerken liste değişmiş olabilir: kitabı yeniden bul
    final eskiListe = _listeler[eskiListeIndex].kitaplar;
    final sira = eskiListe.indexOf(eski);
    if (sira == -1) return;

    if (eskiListeIndex == yeniListeIndex) {
      eskiListe[sira] = sonuc;
    } else {
      eskiListe.removeAt(sira);
      _listeler[yeniListeIndex].kitaplar.add(sonuc);
    }

    if (id != null) {
      // Aynı kitap başka listelerde de varsa onlar da güncellensin
      for (final liste in _listeler) {
        for (var i = 0; i < liste.kitaplar.length; i++) {
          if (liste.kitaplar[i].id == id) liste.kitaplar[i] = sonuc;
        }
      }
    } else if (_anahtar(eski) != _anahtar(sonuc)) {
      // Numarasız kitabın adı değiştiyse eski kayıt raflarda kalmasın
      _baglantilariTemizle(eski);
    }
    notifyListeners();
  }

  // Tür seçilmediyse webdeki "Other" kategorisine girsin
  static String _kategori(String tur) => tur.isEmpty ? 'Other' : tur;

  // Kitabı veritabanından siler (herkes için; raf, favori, puan ve yorumları
  // da silinir) ve tüm listelerden kaldırır. Numarasız kitap sadece listeden çıkar.
  Future<void> kitapSil(int listeIndex, int kitapIndex) async {
    final kitap = _listeler[listeIndex].kitaplar[kitapIndex];
    final id = kitap.id;

    if (id == null) {
      _listeler[listeIndex].kitaplar.remove(kitap);
      _baglantilariTemizle(kitap);
    } else {
      await ApiServisi.kitapSil(id);
      for (final liste in _listeler) {
        liste.kitaplar.removeWhere((k) => k.id == id);
      }
      // Web bu kayıtları zaten sildi: sadece ekrandan kaldır
      RafYoneticisi.instance.kitapSilindi(kitap);
      FavoriYoneticisi.instance.kitapSilindi(kitap);
    }
    notifyListeners();
  }

  // Numarasız (veritabanında olmayan) kitap artık hiçbir listede yoksa
  // raflardan ve favorilerden de çıkar. Veritabanındaki kitaplara dokunmaz:
  // onların raf kayıtları webde, kitap listeden çıksa da geçerli.
  void _baglantilariTemizle(KitapModel kitap) {
    if (kitap.id != null) return;
    final halaVar = _listeler.any(
      (l) => l.kitaplar.any((k) => _anahtar(k) == _anahtar(kitap)),
    );
    if (halaVar) return;
    if (RafYoneticisi.instance.kayit(kitap) != null) {
      RafYoneticisi.instance.cikar(kitap);
    }
    if (FavoriYoneticisi.instance.favoriMi(kitap)) {
      FavoriYoneticisi.instance.degistir(kitap);
    }
  }

  // ---------------- LİSTE İŞLEMLERİ ----------------

  void listeEkle(String baslik) {
    _listeler.add(KitapListesiModel(baslik: baslik, kitaplar: []));
    notifyListeners();
  }

  void listeYenidenAdlandir(int listeIndex, String yeniBaslik) {
    final eski = _listeler[listeIndex];
    _listeler[listeIndex] = KitapListesiModel(
      baslik: yeniBaslik,
      kitaplar: eski.kitaplar,
    );
    notifyListeners();
  }

  void listeSil(int listeIndex) {
    final silinen = _listeler.removeAt(listeIndex);
    for (final kitap in silinen.kitaplar) {
      _baglantilariTemizle(kitap);
    }
    notifyListeners();
  }
}
