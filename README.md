# Nova Dijital Bank · SQL Analitik Projesi

Nova Dijital Bank adını verdiğim kurgusal bir dijital banka için PostgreSQL ile yaptığım bir analiz projesi. Veri sentetik: yaklaşık 2.000 müşteri, Ekim 2024 – Eylül 2026 arası iki yıllık hesap hareketleri, kart harcamaları ve kampanyalar.

Sonuçların özeti tek sayfada: **[Yönetici Raporu](https://yusufbarlas.github.io/nova-bank/)**

## Hangi sorulara cevap aradım

| # | Soru | Ne buldum | Sorgu |
|---|---|---|---|
| 1 | Müşterilerin ne kadarı bizi ana bankası olarak kullanıyor? | 1.594 müşterinin 384'ü (%24) ana, 617'si pasif. En çok eksik olan işaret otomatik talimat: maaşı bize yatan ve bir adım uzakta olan 128 kişinin 123'ünde yok. | [`g2_ana_banka_skoru.sql`](queries/analiz/g2_ana_banka_skoru.sql) |
| 2 | Maaşlar yattıktan sonra başka bankaya kaçıyor mu? | Her ay maaşlı müşterilerin yaklaşık dörtte biri maaşının yarısından fazlasını 3 gün içinde başka bankadaki kendi hesabına gönderiyor. Son 90 günde tahmini fonlama kaybı 1,11 milyon TL; bunun %55'i 113 kişiden geliyor. | [`g1_maas_sizintisi.sql`](queries/analiz/g1_maas_sizintisi.sql) |
| 3 | Müşteriler rakip bankada kart ya da kredi kullanıyor mu? | Aktif müşterilerin %25'i (424 kişi) her ay toplam 4,6 milyon TL'yi rakip bankadaki kart ve kredisine ödüyor. Bu paranın %44'ü tek bir bankanın kredi kartlarına gidiyor. | [`g3_rakibe_giden_para.sql`](queries/analiz/g3_rakibe_giden_para.sql) |
| 4 | Hangi yaş grubu kartla neye harcıyor? | Kategori payları yaşa göre çok değişiyor (akaryakıt 36-50'de %26, 18-25'te %8). Seyahat payı her yaş grubunda yazın ikiye katlanıyor; bu bir mevsim etkisi, gençlere özgü değil. | [`g4_harcama_haritasi.sql`](queries/analiz/g4_harcama_haritasi.sql) |
| 5 | Kart kampanyaları gerçekten işe yaradı mı? | Altı kampanyanın hepsi kendi kategorisinde harcamayı artırdı ama hepsi zarar ettirdi (toplam −39 bin TL). Sebep: indirim kampanyalı harcamanın tamamına veriliyor, komisyon ise sadece ek harcamadan geliyor. Her kampanyada indirim oranı başabaş oranının üstünde kaldı. | [`g5_kampanya_etkisi.sql`](queries/analiz/g5_kampanya_etkisi.sql) |

Her analiz dosyasının sonunda, bulgulardaki sayıları üreten doğrulama sorguları ve sonuçları duruyor.

## Ham veride ne buldum, nasıl temizledim

Analize başlamadan önce veriye 10 kalite kontrolü yaptım ([`g0_veri_kalitesi.sql`](quality/g0_veri_kalitesi.sql)). Beş sorun çıktı:

| Bulgu | Ne yaptım |
|---|---|
| 4 maaş kaydı çıkış olarak yazılmış | Hatalı kaydı silmedim. Bankalarda olduğu gibi ters kayıtla iptal edip doğrusunu ekledim; doğru günü valör tarihi taşıyor ([`003_ters_kayit.sql`](schema/003_ters_kayit.sql)). |
| 10 işlem iki kez yazılmış | Açık hesaplardaki 9 kopyaya ters kayıt yazdım; kapalı hesaptaki 1 kopyayı analizde dışarıda bıraktım. |
| 17 fatura, hesap açık değilken yazılmış | Analizde dışarıda bıraktım. |
| Kampanya 1'in kontrol grubundaki 2 müşteri indirim almış | Bu iki müşteriyi o kampanyanın ölçümünden çıkardım; kontrol grubu 18 kişiye indi. |
| 15 harcama kampanya bittikten bir gün sonra indirim almış | Kampanya dönemine saymadım. |

Bu kararları her sorguda tekrar yazmamak için bir **temiz katman** kurdum ([`01_temiz_katman.sql`](views/01_temiz_katman.sql)): her tablo için bir `v_` view. Bütün analizler ham tablolardan değil bu view'lardan okuyor. Temiz çıkan kontrollerin gerçekten çalıştığını görmek için her birine bilerek hatalı bir kayıt koyup yakaladığını denedim.

Ayrıntısı: [`g0_kararlar.md`](quality/g0_kararlar.md)

## Nasıl kurdum

```
schema/001_schema.sql        18 tablo, kısıtlar
seed/002_seed.sql            sentetik veri
schema/003_ters_kayit.sql    hatalı kayıtların ters kayıtla düzeltilmesi
quality/                     veri kalitesi kontrolleri ve kararlar
views/01_temiz_katman.sql    temiz katman (v_ view'ları)
queries/analiz/              5 analiz sorgusu
views/02_rapor.sql           rapor katmanı (r_ view'ları)
docs/index.html              Yönetici Raporu
```

Akış: ham tablolar → temiz katman → analiz sorguları → rapor view'ları → rapor sayfası. Rapor sayfası veritabanına bağlanmıyor; sayılar rapor view'larından alınıp sayfaya gömüldü.

Sorgularda kullandığım başlıca konular: CTE zincirleri, pencere fonksiyonları, `EXISTS`, `UNION ALL`, koşullu toplama, tarih aralığına göre JOIN. Kampanya analizinde kontrol grubuyla karşılaştırma (farkların farkı) ve kampanya olmayan bir dönemde aynı ölçümü tekrarlayan bir plasebo testi var.

## Çalıştırma

Gerekenler: Docker Desktop, bir SQL istemcisi (ben DBeaver kullandım).

1. `.env.example` dosyasını `.env` adıyla kopyalayıp şifreyi yaz.
2. Veritabanını başlat:
   ```
   docker compose up -d
   ```
3. Dosyaları sırayla yükle (her biri için önce kopyala, sonra çalıştır):
   ```
   docker cp schema/001_schema.sql novabank-db:/tmp/001_schema.sql
   docker exec novabank-db psql -U postgres -d novabank -v ON_ERROR_STOP=1 -f /tmp/001_schema.sql
   ```
   Sıra: `schema/001_schema.sql`, `seed/002_seed.sql`, `schema/003_ters_kayit.sql`, `views/01_temiz_katman.sql`, `views/02_rapor.sql`.
4. Kontrol: `musteriler` 2.000 satır, `islemler` 254.593 satır, `v_islemler` 254.549 satır olmalı.

Veritabanı 5433 portunda çalışıyor (localhost, veritabanı `novabank`, kullanıcı `postgres`). Seed her bilgisayarda aynı veriyi üretiyor, sonuçlar birebir tekrarlanabilir.

## Kapsam ve sınırlar

- **Veri sentetik.** Gerçek bir banka ya da kişiyle ilgisi yok. Eşikler (ör. "maaşın %50'si", "ayda 5 kart harcaması") benim varsayımlarım; gerçek bir bankanın politikasını yansıtmıyor.
- **Banka geliri sadeleştirildi.** Fonlama kaybı (FTP), paranın bir ay hesapta kalacağı varsayımıyla hesaplanmış bir üst sınır. Kampanya kazancında sadece üye işyeri komisyonu var; faiz ve müşterinin uzun vadeli değeri yok. Operasyon giderleri (personel, şube, sistem) hiç yok.
- **Kampanya analizi:** istatistiksel anlamlılık testi yerine plasebo testi kullandım. Toplam kart harcamasına bakan farklar bu testte gürültü çıktığı için kararı kampanyanın kendi kategorisindeki etkiye dayandırdım. Market kampanyasının kontrol grubu 18 kişi.
- **Dijital aktivite** günlük özet olarak tutuluyor; oturum ayrıntısı yok.
