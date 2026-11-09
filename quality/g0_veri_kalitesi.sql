-- G0 veri kalitesi kontrolleri
-- Her sorgu kuralı çiğneyen satırları getirir. Temiz veride sonuç 0 satırdır.

-- G0.1 Yönü, işlem türünün kuralıyla çelişen işlemler
-- Ters kayıtlar ve ters kaydı yazılmış (düzeltilmiş) kayıtlar sayılmaz.
SELECT i.islem_id, i.hesap_id, i.islem_turu_kodu, i.yon, it.yon_kurali,
       i.tutar, i.islem_zamani::date AS islem_gunu
FROM islemler i
INNER JOIN islem_turleri it
    ON i.islem_turu_kodu = it.islem_turu_kodu
WHERE it.yon_kurali <> 'ikisi'
  AND i.yon <> it.yon_kurali
  AND i.ters_kayit_id IS NULL
  AND NOT EXISTS (
      SELECT 1
      FROM islemler t
      WHERE t.ters_kayit_id = i.islem_id
  );

-- G0.2 Kontrol grubunda olduğu kampanyadan indirim almış harcamalar
SELECT kh.harcama_id, kh.kart_id, k.musteri_id, kh.kampanya_id,
       kh.indirim_tutari, kh.harcama_zamani::date AS harcama_gunu
FROM kart_harcamalari kh
INNER JOIN kartlar k
    ON kh.kart_id = k.kart_id
INNER JOIN kampanya_hedefleri kh2
    ON kh2.musteri_id = k.musteri_id
   AND kh2.kampanya_id = kh.kampanya_id
WHERE kh2.grup = 'kontrol';

-- G0.3a Kampanyalı harcama, kampanyanın kategorisinde değil
SELECT h.harcama_id, h.kampanya_id, h.kategori_kodu,
       k.kategori_kodu AS kampanya_kategorisi
FROM kart_harcamalari h
INNER JOIN kampanyalar k
    ON k.kampanya_id = h.kampanya_id
WHERE h.kategori_kodu <> k.kategori_kodu;

-- G0.3b Kampanyalı harcama, kampanyanın tarihleri dışında
SELECT h.harcama_id, h.kart_id, h.kampanya_id, h.harcama_zamani::date AS harcama_gunu,
       k.baslangic, k.bitis, h.indirim_tutari
FROM kart_harcamalari h
INNER JOIN kampanyalar k
    ON k.kampanya_id = h.kampanya_id
WHERE h.harcama_zamani::date NOT BETWEEN k.baslangic AND k.bitis;

-- G0.4 Kredi kartı olmayan karta ait ekstre
SELECT e.kart_id, e.donem, c.kart_turu
FROM kart_ekstreleri e
INNER JOIN kartlar c
    ON c.kart_id = e.kart_id
WHERE c.kart_turu <> 'kredi';

-- G0.5 Müşteri kaydından önce açılmış hesap
SELECT h.hesap_id, h.musteri_id, h.acilis_tarihi, m.kayit_tarihi
FROM hesaplar h
INNER JOIN musteriler m
    ON m.musteri_id = h.musteri_id
WHERE h.acilis_tarihi < m.kayit_tarihi;

-- G0.6a Hesabın açık olmadığı tarihte yazılmış işlem
SELECT i.islem_id, i.hesap_id, i.islem_turu_kodu, i.tutar, i.islem_zamani::date AS islem_gunu,
       h.acilis_tarihi, h.kapanis_tarihi,
       CASE WHEN i.islem_zamani::date < h.acilis_tarihi THEN 'açılıştan önce'
            ELSE 'kapanıştan sonra' END AS sorun
FROM islemler i
INNER JOIN hesaplar h
    ON h.hesap_id = i.hesap_id
WHERE i.islem_zamani::date < h.acilis_tarihi
   OR (h.kapanis_tarihi IS NOT NULL AND i.islem_zamani::date > h.kapanis_tarihi);

-- G0.6b Kart aktif değilken yapılmış harcama
SELECT h.harcama_id, h.kart_id, h.harcama_zamani::date AS harcama_gunu,
       c.aktivasyon_tarihi, c.kapanis_tarihi
FROM kart_harcamalari h
INNER JOIN kartlar c
    ON c.kart_id = h.kart_id
WHERE c.aktivasyon_tarihi IS NULL
   OR h.harcama_zamani::date < c.aktivasyon_tarihi
   OR (c.kapanis_tarihi IS NOT NULL AND h.harcama_zamani::date > c.kapanis_tarihi);

-- G0.7 Aynı işlemin iki kez girilmesi
-- Bir satır = hesabı, tam zamanı, türü, yönü ve tutarı aynı olan kayıt grubu.
-- Ters kayıtlar ve ters kaydı yazılmış (düzeltilmiş) kayıtlar sayılmaz.
SELECT i.hesap_id,
       i.islem_zamani::date    AS islem_tarihi,
       i.islem_turu_kodu,
       i.yon,
       i.tutar,
       count(*)                AS toplam,
       array_agg(i.islem_id)   AS islem_id_listesi
FROM islemler i
WHERE i.ters_kayit_id IS NULL
  AND NOT EXISTS (
      SELECT 1
      FROM islemler t
      WHERE t.ters_kayit_id = i.islem_id
  )
GROUP BY i.hesap_id, i.islem_zamani, i.islem_turu_kodu, i.yon, i.tutar
HAVING count(*) > 1;

-- G0.8a Banka kartı harcamasının defter kaydı yok ya da kredi kartı harcamasının defter kaydı var
SELECT h.harcama_id, h.kart_id, c.kart_turu, h.islem_id
FROM kart_harcamalari h
INNER JOIN kartlar c
    ON c.kart_id = h.kart_id
WHERE (c.kart_turu = 'banka' AND h.islem_id IS NULL)
   OR (c.kart_turu = 'kredi' AND h.islem_id IS NOT NULL);

-- G0.8b Vadesiz TL hesabı olmayan müşteri
SELECT m.musteri_id, m.kayit_tarihi
FROM musteriler m
WHERE NOT EXISTS (
    SELECT 1
    FROM hesaplar h
    WHERE h.musteri_id = m.musteri_id
      AND h.hesap_turu = 'vadesiz'
      AND h.para_birimi = 'TRY'
);

-- G0.8c Harcama tutarı ile defterdeki tutar farklı
SELECT h.harcama_id, h.tutar AS harcama_tutari, i.islem_id, i.tutar AS defter_tutari, i.islem_turu_kodu
FROM kart_harcamalari h
INNER JOIN islemler i
    ON i.islem_id = h.islem_id
WHERE i.tutar <> h.tutar
   OR i.islem_turu_kodu <> 'KART_HARCAMA';

-- G0.9a Veri dönemi dışında kalan tarih (2024-10-01 ile 2026-09-30 arası)
-- Düzeltme kayıtlarında (valör dolu) bakılan tarih valördür.
SELECT 'islemler' AS tablo, count(*) AS satir
FROM islemler
WHERE COALESCE(valor_tarihi, islem_zamani::date) NOT BETWEEN '2024-10-01' AND '2026-09-30'
UNION ALL
SELECT 'kart_harcamalari', count(*)
FROM kart_harcamalari
WHERE harcama_zamani::date NOT BETWEEN '2024-10-01' AND '2026-09-30'
UNION ALL
SELECT 'dijital_aktivite', count(*)
FROM dijital_aktivite
WHERE tarih NOT BETWEEN '2024-10-01' AND '2026-09-30';

-- G0.9b İşlem türüne göre tutar aralığı (göz kontrolü)
SELECT islem_turu_kodu, count(*) AS adet, min(tutar) AS en_kucuk,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY tutar) AS medyan, max(tutar) AS en_buyuk
FROM islemler
GROUP BY islem_turu_kodu
ORDER BY en_buyuk DESC;

-- G0.10 Kurallara uymayan ters kayıtlar
-- Bir satır = kurallardan en az birine uymayan bir ters kayıt (iptal ettiği kayıtla yan yana).
-- Kurallar: aynı hesap, aynı tutar, ters yön, aynı işlem türü; iptal edilen kayıt ters kayıt olamaz.
SELECT iade.islem_id        AS ters_kayit_id,
       iade.hesap_id        AS ters_kayit_hesap,
       asil.islem_id        AS iptal_edilen_islem_id,
       asil.hesap_id        AS iptal_edilen_hesap
FROM islemler asil
INNER JOIN islemler iade
    ON asil.islem_id = iade.ters_kayit_id
WHERE asil.hesap_id <> iade.hesap_id
   OR asil.tutar <> iade.tutar
   OR asil.yon = iade.yon
   OR asil.islem_turu_kodu <> iade.islem_turu_kodu
   OR asil.ters_kayit_id IS NOT NULL;
