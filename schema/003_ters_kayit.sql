-- Migration 003: ters kayıt ve valör
-- G0 raporundaki (8 Kasım 2026) iki bulgunun düzeltmesi:
--   G0.1  çıkış yazılmış 4 maaş: ters kayıt + doğru kayıt
--   G0.7  iki kez yazılmış işlemler: kopyaya ters kayıt (açık hesaplardaki 9 kopya)
-- Kapalı hesaptaki kopya (254560) düzeltilmez; analizde temiz katman çıkarır.
-- Düzeltmeler 9 Kasım 2026'da yazılır; valor_tarihi asıl kaydın gününü gösterir.

BEGIN;

ALTER TABLE islemler
    ADD COLUMN ters_kayit_id BIGINT REFERENCES islemler (islem_id) ON DELETE RESTRICT,  -- iptal ettiği kayıt
    ADD COLUMN valor_tarihi  DATE,                                                        -- boşsa işlem günü
    ADD CONSTRAINT uq_islemler_ters_kayit UNIQUE (ters_kayit_id),
    ADD CONSTRAINT ck_islemler_ters_kayit_kendisi
        CHECK (ters_kayit_id <> islem_id),
    ADD CONSTRAINT ck_islemler_ters_kayit_valor
        CHECK (ters_kayit_id IS NULL OR valor_tarihi IS NOT NULL);


-- G0.1: hatalı maaşların ters kaydı
INSERT INTO islemler (
    hesap_id,
    islem_zamani,
    islem_turu_kodu,
    yon,
    tutar,
    kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    otomatik_talimat,
    ters_kayit_id,
    valor_tarihi
)
SELECT
    hesap_id,
    TIMESTAMPTZ '2026-11-09 10:00:00+03'                AS islem_zamani,
    islem_turu_kodu,
    CASE yon WHEN 'giris' THEN 'cikis' ELSE 'giris' END AS yon,
    tutar,
    'sistem'                                            AS kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    false                                               AS otomatik_talimat,
    islem_id                                            AS ters_kayit_id,
    islem_zamani::date                                  AS valor_tarihi
FROM islemler
WHERE islem_id IN (83367, 125718, 128337, 178549)
  AND islem_turu_kodu = 'MAAS'
  AND yon = 'cikis';


-- G0.1: maaşların doğru kaydı
INSERT INTO islemler (
    hesap_id,
    islem_zamani,
    islem_turu_kodu,
    yon,
    tutar,
    kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    otomatik_talimat,
    valor_tarihi
)
SELECT
    hesap_id,
    TIMESTAMPTZ '2026-11-09 10:00:00+03'                AS islem_zamani,
    islem_turu_kodu,
    'giris'                                             AS yon,
    tutar,
    'sistem'                                            AS kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    false                                               AS otomatik_talimat,
    islem_zamani::date                                  AS valor_tarihi
FROM islemler
WHERE islem_id IN (83367, 125718, 128337, 178549)
  AND islem_turu_kodu = 'MAAS'
  AND yon = 'cikis';


-- G0.7: kopyaların ters kaydı (her gruptaki büyük islem_id kopyadır)
INSERT INTO islemler (
    hesap_id,
    islem_zamani,
    islem_turu_kodu,
    yon,
    tutar,
    kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    otomatik_talimat,
    ters_kayit_id,
    valor_tarihi
)
SELECT
    hesap_id,
    TIMESTAMPTZ '2026-11-09 10:00:00+03'                AS islem_zamani,
    islem_turu_kodu,
    CASE yon WHEN 'giris' THEN 'cikis' ELSE 'giris' END AS yon,
    tutar,
    'sistem'                                            AS kanal,
    karsi_hesap_id,
    karsi_banka_kodu,
    kendi_hesabina,
    false                                               AS otomatik_talimat,
    islem_id                                            AS ters_kayit_id,
    islem_zamani::date                                  AS valor_tarihi
FROM islemler
WHERE islem_id IN (254556, 254557, 254558, 254559, 254561,
                   254562, 254563, 254564, 254565);

COMMIT;
