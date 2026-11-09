-- Temiz katman: analizler ham tablolardan değil bu view'lardan okur.
-- G0 kararları (quality/g0_kararlar.md) burada bir kez uygulanır.
-- Kurallar genel yazılır; yeni veri geldiğinde kendiliğinden uygulanır.
-- Dosya tekrar çalıştırılabilir (CREATE OR REPLACE).

BEGIN;

-- Değişiklik gerekmeyen tablolar: aynı sütunlar, aynı satırlar
CREATE OR REPLACE VIEW v_bankalar AS
SELECT
    banka_kodu,
    banka_adi
FROM bankalar;

CREATE OR REPLACE VIEW v_islem_turleri AS
SELECT
    islem_turu_kodu,
    islem_turu_adi,
    yon_kurali
FROM islem_turleri;

CREATE OR REPLACE VIEW v_isyeri_kategorileri AS
SELECT
    kategori_kodu,
    kategori_adi
FROM isyeri_kategorileri;

CREATE OR REPLACE VIEW v_subeler AS
SELECT
    sube_id,
    sube_adi,
    birim_turu,
    sehir,
    ust_birim_id
FROM subeler;

CREATE OR REPLACE VIEW v_musteriler AS
SELECT
    musteri_id,
    ad,
    soyad,
    dogum_tarihi,
    sehir,
    edinim_kanali,
    kayit_tarihi,
    risk_profili,
    durum,
    kapanis_tarihi
FROM musteriler;

CREATE OR REPLACE VIEW v_dijital_basvurular AS
SELECT
    basvuru_id,
    indirme_tarihi,
    kimlik_dogrulama_tarihi,
    onay_tarihi,
    red_nedeni,
    musteri_id
FROM dijital_basvurular;

CREATE OR REPLACE VIEW v_hesaplar AS
SELECT
    hesap_id,
    musteri_id,
    sube_id,
    hesap_turu,
    para_birimi,
    faiz_orani,
    acilis_tarihi,
    durum,
    kapanis_tarihi
FROM hesaplar;

CREATE OR REPLACE VIEW v_doviz_kurlari AS
SELECT
    tarih,
    para_birimi,
    kur_try
FROM doviz_kurlari;

CREATE OR REPLACE VIEW v_referans_faizler AS
SELECT
    ay,
    yillik_oran
FROM referans_faizler;

CREATE OR REPLACE VIEW v_dijital_aktivite AS
SELECT
    musteri_id,
    tarih,
    giris_sayisi
FROM dijital_aktivite;

CREATE OR REPLACE VIEW v_kartlar AS
SELECT
    kart_id,
    musteri_id,
    hesap_id,
    kart_turu,
    kart_limiti,
    basvuru_tarihi,
    aktivasyon_tarihi,
    durum,
    kapanis_tarihi
FROM kartlar;

CREATE OR REPLACE VIEW v_kart_ekstreleri AS
SELECT
    kart_id,
    donem,
    kesim_tarihi,
    son_odeme_tarihi,
    donem_limiti,
    ekstre_borcu,
    asgari_tutar,
    odenen_tutar,
    asgari_odeme_tarihi
FROM kart_ekstreleri;

CREATE OR REPLACE VIEW v_kampanyalar AS
SELECT
    kampanya_id,
    kampanya_adi,
    kategori_kodu,
    indirim_orani,
    baslangic,
    bitis
FROM kampanyalar;

CREATE OR REPLACE VIEW v_krediler AS
SELECT
    kredi_id,
    musteri_id,
    hesap_id,
    kredi_turu,
    anapara,
    faiz_orani,
    vade_ay,
    kullandirim_tarihi,
    durum
FROM krediler;

CREATE OR REPLACE VIEW v_kredi_taksitleri AS
SELECT
    kredi_id,
    taksit_no,
    vade_tarihi,
    anapara_tutari,
    faiz_tutari,
    odeme_tarihi
FROM kredi_taksitleri;


-- Hesap defteri
--   G0.1, G0.7: ters kayıtlar ve iptal ettikleri kayıtlar çıkarılır (çift toplamda sıfır eder)
--   G0.6: hesap açık değilken yazılmış işlemler çıkarılır
--   G0.7: çözülmemiş kopyalarda en küçük islem_id kalır
--   analiz_tarihi: valör varsa valör, yoksa işlem günü
CREATE OR REPLACE VIEW v_islemler AS
WITH duzeltilmemis AS (
    SELECT i.*
    FROM islemler i
    WHERE i.ters_kayit_id IS NULL
      AND NOT EXISTS (
          SELECT 1
          FROM islemler t
          WHERE t.ters_kayit_id = i.islem_id
      )
),
hesap_acikken AS (
    SELECT d.*
    FROM duzeltilmemis d
    INNER JOIN hesaplar h
        ON h.hesap_id = d.hesap_id
    WHERE d.islem_zamani::date >= h.acilis_tarihi
      AND (h.kapanis_tarihi IS NULL OR d.islem_zamani::date <= h.kapanis_tarihi)
),
kopya_sirali AS (
    SELECT a.*,
           row_number() OVER (
               PARTITION BY a.hesap_id, a.islem_zamani, a.islem_turu_kodu, a.yon, a.tutar
               ORDER BY a.islem_id
           ) AS kopya_sirasi
    FROM hesap_acikken a
)
SELECT
    islem_id,
    hesap_id,
    islem_zamani,
    COALESCE(valor_tarihi, islem_zamani::date) AS analiz_tarihi,
    islem_turu_kodu,
    yon,
    tutar,
    kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    otomatik_talimat
FROM kopya_sirali
WHERE kopya_sirasi = 1;


-- Kart harcamaları
--   G0.3: bütün harcamalar kalır; kampanya_donemi_icinde, indirimin kampanya
--   tarihleri içinde verilip verilmediğini söyler (kampanyasızsa false)
CREATE OR REPLACE VIEW v_kart_harcamalari AS
SELECT
    kh.harcama_id,
    kh.kart_id,
    kh.harcama_zamani,
    kh.tutar,
    kh.kategori_kodu,
    kh.kampanya_id,
    kh.indirim_tutari,
    kh.taksit_sayisi,
    kh.uye_isyeri_komisyonu,
    kh.islem_id,
    COALESCE(kh.harcama_zamani::date BETWEEN k.baslangic AND k.bitis, false) AS kampanya_donemi_icinde
FROM kart_harcamalari kh
LEFT JOIN kampanyalar k
    ON k.kampanya_id = kh.kampanya_id;


-- Kampanya hedefleri
--   G0.2: kontrol grubundayken o kampanyadan indirim almış müşteri,
--   o kampanyanın ölçümünden çıkarılır
CREATE OR REPLACE VIEW v_kampanya_hedefleri AS
SELECT
    h.kampanya_id,
    h.musteri_id,
    h.grup,
    h.atama_tarihi
FROM kampanya_hedefleri h
WHERE NOT (
    h.grup = 'kontrol'
    AND EXISTS (
        SELECT 1
        FROM kart_harcamalari kh
        INNER JOIN kartlar k
            ON k.kart_id = kh.kart_id
        WHERE k.musteri_id = h.musteri_id
          AND kh.kampanya_id = h.kampanya_id
    )
);

COMMIT;
