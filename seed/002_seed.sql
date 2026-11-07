-- =====================================================================
-- Nova Dijital Bank - seed/002_seed.sql
-- Amaç     : 18 tabloyu 2 yıllık (2024-10-01 ile 2026-09-30 arası) sahte veriyle doldurur.
-- Çalıştır : Önce schema/001_schema.sql, sonra bu dosya. DBeaver: Alt + X.
-- Süre     : Bilgisayara göre 3-5 dakika.
-- Not      : Tüm veriler hayalidir. Gerçek kişi ya da kurumla ilgisi yoktur.
--            Dosya baştan çalıştırılabilir: önce veri tablolarını boşaltır.
-- Yöntem   : Rastgelelik random() ile değil, md5 tabanlı bir fonksiyonla üretilir.
--            Böylece aynı dosya her bilgisayarda ve her PostgreSQL sürümünde
--            birebir aynı veriyi üretir (sorgu planından bağımsız).
-- =====================================================================

BEGIN;
SET timezone TO 'Europe/Istanbul';

-- ---------------------------------------------------------------------
-- 0. Temizlik ve yardımcı fonksiyonlar
-- ---------------------------------------------------------------------
TRUNCATE kredi_taksitleri, krediler, kart_harcamalari, kampanya_hedefleri, kampanyalar,
         kart_ekstreleri, kartlar, dijital_aktivite, islemler, referans_faizler,
         doviz_kurlari, hesaplar, dijital_basvurular, musteriler, subeler
RESTART IDENTITY CASCADE;

DROP SCHEMA IF EXISTS uretim CASCADE;
CREATE SCHEMA uretim;   -- üretim sırasında kullanılan geçici alan; sonunda silinir

-- r(anahtar): anahtara göre her zaman aynı çıkan 0-1 arası sayı
CREATE FUNCTION uretim.r(k text) RETURNS numeric
LANGUAGE sql IMMUTABLE AS
$$ SELECT ('x' || '00000000' || substr(md5(k), 1, 8))::bit(64)::bigint / 4294967296.0 $$;

-- ri(anahtar, a, b): a ile b arasında (ikisi dahil) tam sayı
CREATE FUNCTION uretim.ri(k text, a int, b int) RETURNS int
LANGUAGE sql IMMUTABLE AS
$$ SELECT a + floor(uretim.r(k) * (b - a + 1))::int $$;

-- sec(anahtar, liste): listeden bir eleman
CREATE FUNCTION uretim.sec(k text, liste text[]) RETURNS text
LANGUAGE sql IMMUTABLE AS
$$ SELECT liste[1 + floor(uretim.r(k) * array_length(liste, 1))::int] $$;

-- zt(gün, saat, dakika): İstanbul saatine göre zaman damgası
CREATE FUNCTION uretim.zt(d date, h int, mi int) RETURNS timestamptz
LANGUAGE sql IMMUTABLE AS
$$ SELECT (d + make_time(h, mi, 0)) AT TIME ZONE 'Europe/Istanbul' $$;

-- ayin_gunu(ay, gün): ayın o günü; ay kısaysa ayın son günü
CREATE FUNCTION uretim.ayin_gunu(ay date, g int) RETURNS date
LANGUAGE sql IMMUTABLE AS
$$ SELECT LEAST(ay + (g - 1), (date_trunc('month', ay) + INTERVAL '1 month - 1 day')::date) $$;

-- ---------------------------------------------------------------------
-- 1. Şubeler
-- ---------------------------------------------------------------------
INSERT INTO subeler (sube_adi, birim_turu, sehir, ust_birim_id) VALUES
    ('Genel Müdürlük', 'genel_mudurluk', 'İstanbul', NULL);
INSERT INTO subeler (sube_adi, birim_turu, sehir, ust_birim_id) VALUES
    ('Marmara Bölge', 'bolge', 'İstanbul', 1),
    ('İç Anadolu Bölge', 'bolge', 'Ankara', 1),
    ('Ege ve Akdeniz Bölge', 'bolge', 'İzmir', 1);
INSERT INTO subeler (sube_adi, birim_turu, sehir, ust_birim_id) VALUES
    ('Kadıköy Şube', 'sube', 'İstanbul', 2),
    ('Levent Şube', 'sube', 'İstanbul', 2),
    ('Bursa Şube', 'sube', 'Bursa', 2),
    ('Çankaya Şube', 'sube', 'Ankara', 3),
    ('Konya Şube', 'sube', 'Konya', 3),
    ('Alsancak Şube', 'sube', 'İzmir', 4),
    ('Antalya Şube', 'sube', 'Antalya', 4),
    ('Dijital Şube', 'dijital', 'İstanbul', 1);

-- ---------------------------------------------------------------------
-- 2. Takvim, kurlar, referans faizler
-- ---------------------------------------------------------------------
CREATE TABLE uretim.gun AS
SELECT d::date AS tarih, (d::date - DATE '2024-10-01') AS gun_no
FROM generate_series(DATE '2024-10-01', DATE '2026-09-30', INTERVAL '1 day') AS d;

CREATE TABLE uretim.ay AS
SELECT a::date AS ay, row_number() OVER (ORDER BY a) - 1 AS ay_no
FROM generate_series(DATE '2024-10-01', DATE '2026-09-01', INTERVAL '1 month') AS a;

INSERT INTO doviz_kurlari (tarih, para_birimi, kur_try)
SELECT g.tarih, 'USD',
       round((34.2 * power(1.000407, g.gun_no)
              * CASE WHEN g.tarih >= DATE '2025-03-20' THEN 1.06 ELSE 1 END
              * (1 + (uretim.r('usd' || g.tarih) - 0.5) * 0.006))::numeric, 4)
FROM uretim.gun g
WHERE g.tarih NOT IN (DATE '2025-06-07', DATE '2026-01-11');

INSERT INTO doviz_kurlari (tarih, para_birimi, kur_try)
SELECT k.tarih, 'EUR',
       round(k.kur_try * (1.07 + 0.03 * sin((k.tarih - DATE '2024-10-01') / 120.0))::numeric, 4)
FROM doviz_kurlari k
WHERE k.para_birimi = 'USD';

INSERT INTO referans_faizler (ay, yillik_oran)
SELECT a.ay,
       round((50 - a.ay_no * 0.55 + CASE WHEN a.ay_no BETWEEN 5 AND 7 THEN 3 ELSE 0 END)::numeric, 2)
FROM uretim.ay a;

-- ---------------------------------------------------------------------
-- 3. Müşteri profilleri (geçici) ve müşteriler
-- ---------------------------------------------------------------------
CREATE TABLE uretim.m AS
WITH t AS (
    SELECT gs AS id,
           (DATE '2024-10-01' + floor(729 * power(uretim.r('kg' || gs), 0.75))::int) AS kayit,
           uretim.r('kn' || gs) AS r_kanal,
           18 + floor(52 * power(uretim.r('ys' || gs), 1.6))::int AS yas,
           uretim.r('ma' || gs) AS r_maas,
           uretim.r('kk' || gs) AS r_kk,
           uretim.r('sz' || gs) AS r_sz,
           uretim.r('cz' || gs) AS r_cinsiyet
    FROM generate_series(1, 2000) AS gs
), t2 AS (
    SELECT t.*,
           CASE WHEN r_kanal < 0.70 THEN 'mobil' WHEN r_kanal < 0.88 THEN 'web' ELSE 'sube' END AS kanal,
           CASE WHEN yas <= 25 THEN '18-25' WHEN yas <= 35 THEN '26-35'
                WHEN yas <= 50 THEN '36-50' ELSE '51+' END AS yas_grubu
    FROM t
), t3 AS (
    SELECT t2.*,
           r_maas < CASE yas_grubu WHEN '18-25' THEN 0.40 WHEN '26-35' THEN 0.65
                                   WHEN '36-50' THEN 0.65 ELSE 0.35 END AS maas_var,
           r_kk < CASE WHEN yas <= 21 THEN 0.15 ELSE 0.30 END
                  + CASE WHEN r_maas < 0.5 THEN 0.20 ELSE 0 END AS kredi_karti
    FROM t2
)
SELECT t3.*,
       -- maaş
       CASE WHEN maas_var THEN 22000 + round(90000 * power(uretim.r('mt' || id), 2) / 100) * 100 END AS maas_tutari,
       (ARRAY[1, 5, 10, 15, 20, 25])[uretim.ri('mg' || id, 1, 6)] AS maas_gunu,
       uretim.sec('mb' || id, ARRAY['B01','B02','B03','B04','B05']) AS isveren_bankasi,
       CASE WHEN maas_var THEN
            kayit + CASE WHEN uretim.r('me' || id) < 0.6 THEN uretim.ri('md' || id, 5, 85)
                         ELSE uretim.ri('md' || id, 95, 330) END END AS maas_baslangic,
       -- aktarım profili
       CASE WHEN NOT maas_var THEN 'yok'
            WHEN r_sz < 0.30 + CASE WHEN yas_grubu = '26-35' THEN 0.22 ELSE 0 END
                             - CASE WHEN kredi_karti THEN 0.18 ELSE 0 END THEN 'yuksek'
            WHEN r_sz < 0.55 + CASE WHEN yas_grubu = '26-35' THEN 0.22 ELSE 0 END
                             - CASE WHEN kredi_karti THEN 0.18 ELSE 0 END THEN 'orta'
            ELSE 'dusuk' END AS aktarim_profili,
       uretim.sec('kb' || id, ARRAY['B01','B03','B05','B01','B02']) AS kendi_diger_banka,
       uretim.r('cz' || id) < 0.5 AS kadin,
       uretim.r('tl' || id) AS r_talimat,
       uretim.r('rk' || id) AS r_rakip_kart,
       uretim.r('rc' || id) AS r_rakip_kredi,
       uretim.r('kp' || id) AS r_kapanis,
       uretim.r('ch' || id) AS r_churn,
       uretim.r('st' || id) AS r_stres
FROM t3;

-- ikinci aşama profil alanları
ALTER TABLE uretim.m
    ADD COLUMN aktarim_orani numeric, ADD COLUMN talimat boolean, ADD COLUMN talimat_baslangic date,
    ADD COLUMN rakip_kart_bankasi text, ADD COLUMN rakip_kart_tutari numeric,
    ADD COLUMN rakip_kredi_bankasi text, ADD COLUMN rakip_kredi_tutari numeric,
    ADD COLUMN kapanis date, ADD COLUMN churn_baslangic date, ADD COLUMN maas_kesilir boolean,
    ADD COLUMN stres boolean, ADD COLUMN kira_var boolean, ADD COLUMN birikim numeric,
    ADD COLUMN vadeli boolean, ADD COLUMN usd boolean, ADD COLUMN eur boolean,
    ADD COLUMN banka_karti boolean, ADD COLUMN bk_aktivasyon date, ADD COLUMN kk_basvuru date,
    ADD COLUMN kk_aktivasyon date, ADD COLUMN kk_limit numeric, ADD COLUMN kk_limit_artis date,
    ADD COLUMN kk_kullanim numeric;

UPDATE uretim.m SET
    aktarim_orani = CASE aktarim_profili
        WHEN 'yuksek' THEN 0.70 + 0.25 * uretim.r('ao' || id)
        WHEN 'orta'   THEN 0.20 + 0.30 * uretim.r('ao' || id)
        ELSE 0 END,
    talimat = r_talimat < 0.15 + CASE WHEN maas_var THEN 0.15 ELSE 0 END
                               + CASE WHEN aktarim_profili = 'dusuk' THEN 0.25 ELSE 0 END
                               + CASE WHEN kredi_karti THEN 0.05 ELSE 0 END,
    talimat_baslangic = kayit + CASE WHEN uretim.r('tb' || id) < 0.45 THEN uretim.ri('td' || id, 10, 85)
                                     ELSE uretim.ri('td' || id, 95, 400) END,
    rakip_kart_bankasi = CASE WHEN r_rakip_kart < CASE WHEN kredi_karti THEN 0.12 ELSE 0.35 END
                              THEN CASE WHEN uretim.r('rb' || id) < 0.6 THEN 'B02'
                                        ELSE uretim.sec('rb2' || id, ARRAY['B01','B03','B05']) END END,
    rakip_kart_tutari = 4000 + round(14000 * uretim.r('rt' || id) / 100) * 100,
    rakip_kredi_bankasi = CASE WHEN r_rakip_kredi < 0.10
                               THEN CASE WHEN uretim.r('rkb' || id) < 0.7 THEN 'B04' ELSE 'B03' END END,
    rakip_kredi_tutari = 3000 + round(9000 * uretim.r('rkt' || id) / 100) * 100,
    kira_var = uretim.r('ki' || id) < 0.40,
    birikim = CASE WHEN uretim.r('bi' || id) < 0.60
                   THEN 5000 + round(245000 * power(uretim.r('bt' || id), 2) / 100) * 100 ELSE 0 END,
    vadeli = uretim.r('vd' || id) < CASE WHEN yas >= 36 THEN 0.35 ELSE 0.22 END,
    usd = uretim.r('us' || id) < 0.12,
    eur = uretim.r('eu' || id) < 0.05,
    banka_karti = uretim.r('bk' || id) < 0.85,
    stres = kredi_karti AND r_stres < 0.10 + CASE WHEN yas <= 25 THEN 0.10 ELSE 0 END
                                           + CASE WHEN r_rakip_kredi < 0.10 THEN 0.10 ELSE 0 END;

UPDATE uretim.m SET
    bk_aktivasyon = CASE WHEN banka_karti AND uretim.r('ba' || id) < 0.92
                         THEN kayit + uretim.ri('bad' || id, 1, 20) END,
    kk_basvuru = CASE WHEN kredi_karti THEN kayit + uretim.ri('kkb' || id, 0, 300) END;

UPDATE uretim.m SET
    kk_aktivasyon = CASE WHEN kredi_karti AND uretim.r('kka' || id) < 0.90
                         THEN kk_basvuru + uretim.ri('kkd' || id, 2, 15) END,
    kk_limit = CASE WHEN kredi_karti THEN
                    CASE WHEN maas_var THEN round(maas_tutari * (1 + 1.5 * uretim.r('kl' || id)) / 1000) * 1000
                         ELSE 10000 + round(30000 * uretim.r('kl' || id) / 1000) * 1000 END END,
    kk_limit_artis = CASE WHEN kredi_karti AND uretim.r('kla' || id) < 0.30
                          THEN kk_basvuru + uretim.ri('klad' || id, 180, 360) END,
    kk_kullanim = CASE WHEN stres THEN 0.70 + 0.35 * uretim.r('ku' || id)
                       ELSE 0.05 + 0.55 * power(uretim.r('ku' || id), 1.5) END;

-- kapanış ve kullanım süresi
UPDATE uretim.m SET
    kapanis = CASE WHEN r_kapanis < 0.06 AND kayit < DATE '2026-06-01'
                   THEN LEAST(kayit + uretim.ri('kpd' || id, 90, 600), DATE '2026-09-20') END;

UPDATE uretim.m SET
    churn_baslangic = CASE WHEN r_churn < GREATEST(0.05,
                                0.45
                              - CASE WHEN bk_aktivasyon <= kayit + 90 THEN 0.10 ELSE 0 END
                              - CASE WHEN talimat AND talimat_baslangic <= kayit + 90 THEN 0.15 ELSE 0 END
                              - CASE WHEN maas_var AND maas_baslangic <= kayit + 90 THEN 0.25 ELSE 0 END
                              + CASE WHEN kanal = 'web' THEN 0.10 ELSE 0 END)
                           THEN kayit + uretim.ri('chd' || id, 60, 330) END,
    maas_kesilir = uretim.r('mk' || id) < 0.6;

UPDATE uretim.m SET churn_baslangic = NULL
WHERE churn_baslangic > DATE '2026-09-30' OR kapanis IS NOT NULL;

-- müşteriler
INSERT INTO musteriler (musteri_id, ad, soyad, dogum_tarihi, sehir, edinim_kanali, kayit_tarihi,
                        risk_profili, durum, kapanis_tarihi)
OVERRIDING SYSTEM VALUE
SELECT id,
       CASE WHEN kadin
            THEN uretim.sec('ad' || id, ARRAY['Ayşe','Fatma','Zeynep','Elif','Emine','Merve','Esra','Büşra',
                 'Selin','Deniz','Ece','Derya','Gamze','Hande','İrem','Kübra','Melike','Nur','Özge',
                 'Pınar','Seda','Tuğba','Yasemin','Ebru'])
            ELSE uretim.sec('ad' || id, ARRAY['Mehmet','Mustafa','Ahmet','Ali','Hüseyin','Hasan','İbrahim',
                 'Murat','Emre','Burak','Can','Cem','Eren','Furkan','Kaan','Mert','Oğuz','Serkan',
                 'Tolga','Umut','Yusuf','Onur','Barış','Kerem']) END,
       uretim.sec('sa' || id, ARRAY['Yılmaz','Kaya','Demir','Şahin','Çelik','Yıldız','Yıldırım','Öztürk',
            'Aydın','Özdemir','Arslan','Doğan','Kılıç','Aslan','Çetin','Kara','Koç','Kurt','Özkan',
            'Şimşek','Polat','Güneş','Aksoy','Bulut','Tekin','Ünal','Acar','Korkmaz','Turan','Uçar',
            'Taş','Ateş','Keskin','Altun','Sarı','Erdem','Duman','Kaplan']),
       (kayit - make_interval(years => yas))::date - uretim.ri('dg' || id, 0, 360),
       CASE WHEN uretim.r('sh' || id) < 0.35 THEN 'İstanbul'
            WHEN uretim.r('sh' || id) < 0.50 THEN 'Ankara'
            WHEN uretim.r('sh' || id) < 0.62 THEN 'İzmir'
            WHEN uretim.r('sh' || id) < 0.70 THEN 'Bursa'
            WHEN uretim.r('sh' || id) < 0.77 THEN 'Antalya'
            WHEN uretim.r('sh' || id) < 0.82 THEN 'Konya'
            WHEN uretim.r('sh' || id) < 0.87 THEN 'Adana'
            WHEN uretim.r('sh' || id) < 0.92 THEN 'Kocaeli'
            WHEN uretim.r('sh' || id) < 0.96 THEN 'Gaziantep'
            ELSE 'Kayseri' END,
       kanal, kayit, uretim.ri('rp' || id, 1, 5),
       CASE WHEN kapanis IS NULL THEN 'acik' ELSE 'kapali' END,
       kapanis
FROM uretim.m
ORDER BY id;

-- ---------------------------------------------------------------------
-- 4. Dijital başvurular (dönüşen + dönüşmeyen)
-- ---------------------------------------------------------------------
INSERT INTO dijital_basvurular (indirme_tarihi, kimlik_dogrulama_tarihi, onay_tarihi, red_nedeni, musteri_id)
SELECT b.indirme, b.dogrulama, b.onay, b.red, b.musteri_id
FROM (
    SELECT m.kayit - uretim.ri('bi1' || m.id, 0, 7) - uretim.ri('bi2' || m.id, 0, 2) AS indirme,
           m.kayit - uretim.ri('bi2' || m.id, 0, 2) AS dogrulama,
           m.kayit AS onay, NULL::text AS red, m.id AS musteri_id, m.kayit AS sira
    FROM uretim.m m
    WHERE m.kanal IN ('mobil', 'web')
    UNION ALL
    SELECT d AS indirme,
           CASE WHEN uretim.r('bd' || gs) < 0.35 THEN d + uretim.ri('bdd' || gs, 0, 3) END,
           NULL::date,
           CASE WHEN uretim.r('bd' || gs) < 0.25
                THEN uretim.sec('br' || gs, ARRAY['Kimlik belgesi okunamadı', 'Yüz doğrulama başarısız',
                                                  'Eksik bilgi', 'Risk değerlendirmesi']) END,
           NULL::int, d
    FROM (SELECT gs, DATE '2024-10-01' + floor(725 * power(uretim.r('bx' || gs), 0.75))::int AS d
          FROM generate_series(1, 1250) AS gs) x
) b
ORDER BY b.sira, b.musteri_id NULLS LAST, b.indirme;

-- ---------------------------------------------------------------------
-- 5. Hesaplar
-- ---------------------------------------------------------------------
CREATE TABLE uretim.h (
    hesap_id int PRIMARY KEY, musteri_id int, tur text, pb text, faiz numeric,
    acilis date, kapanis date, sube_id int, rol text
);

-- her müşterinin bir TL vadesiz hesabı (rol: ana)
INSERT INTO uretim.h
SELECT m.id, m.id, 'vadesiz', 'TRY', NULL, m.kayit, m.kapanis,
       CASE WHEN m.kanal = 'sube' THEN
            CASE (SELECT c.sehir FROM musteriler c WHERE c.musteri_id = m.id)
                 WHEN 'İstanbul' THEN 5 + uretim.ri('sb' || m.id, 0, 1)
                 WHEN 'Bursa' THEN 7 WHEN 'Ankara' THEN 8 WHEN 'Konya' THEN 9
                 WHEN 'İzmir' THEN 10 WHEN 'Antalya' THEN 11
                 ELSE 5 + uretim.ri('sb' || m.id, 0, 6) END
            ELSE 12 END,
       'ana'
FROM uretim.m m;

-- vadeli TL hesap
INSERT INTO uretim.h
SELECT 2000 + row_number() OVER (ORDER BY m.id), m.id, 'vadeli', 'TRY',
       NULL, a.acilis,
       CASE WHEN m.kapanis IS NOT NULL THEN m.kapanis
            WHEN uretim.r('vk' || m.id) < 0.15 AND a.acilis + 250 < DATE '2026-09-30' THEN a.acilis + 250 END,
       h.sube_id, 'vadeli'
FROM uretim.m m
JOIN uretim.h h ON h.hesap_id = m.id
CROSS JOIN LATERAL (SELECT m.kayit + uretim.ri('va' || m.id, 10, 300) AS acilis) a
WHERE m.vadeli AND a.acilis < DATE '2026-09-15' AND (m.kapanis IS NULL OR a.acilis < m.kapanis);

UPDATE uretim.h h SET faiz = round(r.yillik_oran - uretim.ri('vf' || h.hesap_id, 3, 8), 2)
FROM referans_faizler r
WHERE h.tur = 'vadeli' AND r.ay = date_trunc('month', h.acilis)::date;

-- döviz hesapları
INSERT INTO uretim.h
SELECT 3000 + row_number() OVER (ORDER BY m.id, d.pb), m.id, 'vadesiz', d.pb, NULL,
       m.kayit + uretim.ri('da' || m.id || d.pb, 5, 200), m.kapanis, h.sube_id, 'doviz'
FROM uretim.m m
JOIN uretim.h h ON h.hesap_id = m.id
CROSS JOIN LATERAL (VALUES ('USD', m.usd), ('EUR', m.eur)) AS d(pb, var)
WHERE d.var AND m.kayit + uretim.ri('da' || m.id || d.pb, 5, 200) < DATE '2026-09-15'
  AND (m.kapanis IS NULL OR m.kayit + uretim.ri('da' || m.id || d.pb, 5, 200) < m.kapanis);

INSERT INTO hesaplar (hesap_id, musteri_id, sube_id, hesap_turu, para_birimi, faiz_orani,
                      acilis_tarihi, durum, kapanis_tarihi)
OVERRIDING SYSTEM VALUE
SELECT hesap_id, musteri_id, sube_id, tur, pb, faiz, acilis,
       CASE WHEN kapanis IS NULL THEN 'acik' ELSE 'kapali' END, kapanis
FROM uretim.h
ORDER BY hesap_id;

-- ---------------------------------------------------------------------
-- 6. Müşteri ve ay tablosu
-- ---------------------------------------------------------------------
CREATE TABLE uretim.ma AS
SELECT m.id AS musteri_id, a.ay, a.ay_no,
       CASE WHEN m.churn_baslangic IS NULL OR a.ay < date_trunc('month', m.churn_baslangic) THEN 1.0
            WHEN a.ay = date_trunc('month', m.churn_baslangic) THEN 0.6
            WHEN a.ay = date_trunc('month', m.churn_baslangic) + INTERVAL '1 month' THEN 0.3
            WHEN a.ay = date_trunc('month', m.churn_baslangic) + INTERVAL '2 month' THEN 0.08
            ELSE 0 END AS carpan
FROM uretim.m m
JOIN uretim.ay a ON a.ay >= date_trunc('month', m.kayit)
                AND (m.kapanis IS NULL OR a.ay <= date_trunc('month', m.kapanis));

-- ---------------------------------------------------------------------
-- 7. İşlemler (önce geçici tabloda toplanır)
-- ---------------------------------------------------------------------
CREATE TABLE uretim.isl (
    anahtar text PRIMARY KEY, hesap_id int, zaman timestamptz, tur text, yon text,
    tutar numeric(14,2), kanal text, karsi_hesap int, karsi_banka text,
    kendi boolean, talimat boolean DEFAULT false
);

-- yardımcı: işlem günü o ayın içinde ve hesabın açık olduğu dönemde mi?
CREATE FUNCTION uretim.gecerli(hid int, z timestamptz) RETURNS boolean
LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM uretim.h h
                  WHERE h.hesap_id = hid AND z::date >= h.acilis
                    AND (h.kapanis IS NULL OR z::date <= h.kapanis)
                    AND z::date <= DATE '2026-09-30') $$;

-- 7a. maaş
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka)
SELECT 'maas-' || m.id || '-' || ma.ay_no, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, m.maas_gunu), 9, uretim.ri('mz' || m.id || ma.ay_no, 0, 59)),
       'MAAS', 'giris',
       m.maas_tutari * CASE WHEN ma.ay >= DATE '2026-07-01' THEN 1.56
                            WHEN ma.ay >= DATE '2025-07-01' THEN 1.25 ELSE 1 END,
       'sistem', m.isveren_bankasi
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE m.maas_var
  AND uretim.ayin_gunu(ma.ay, m.maas_gunu) >= m.maas_baslangic
  AND NOT (m.churn_baslangic IS NOT NULL AND m.maas_kesilir
           AND ma.ay >= date_trunc('month', m.churn_baslangic) + INTERVAL '1 month');

DELETE FROM uretim.isl WHERE tur = 'MAAS' AND NOT uretim.gecerli(hesap_id, zaman);

-- 7b. maaşın kendi başka banka hesabına aktarılması
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'akt-' || i.anahtar, i.hesap_id,
       i.zaman + make_interval(days => CASE WHEN m.aktarim_profili = 'yuksek'
                                            THEN uretim.ri('ag' || i.anahtar, 0, 2)
                                            ELSE uretim.ri('ag' || i.anahtar, 0, 6) END,
                               hours => uretim.ri('ah' || i.anahtar, 2, 12)),
       CASE WHEN round(i.tutar * m.aktarim_orani * (0.9 + 0.2 * uretim.r('aa' || i.anahtar)), -2) <= 50000
            THEN 'FAST' ELSE 'EFT' END,
       'cikis',
       round(i.tutar * m.aktarim_orani * (0.9 + 0.2 * uretim.r('aa' || i.anahtar)), -2),
       'mobil', m.kendi_diger_banka, true
FROM uretim.isl i
JOIN uretim.m m ON m.id = i.hesap_id
WHERE i.tur = 'MAAS' AND m.aktarim_profili IN ('yuksek', 'orta')
  AND uretim.r('ap' || i.anahtar) < 0.93;

-- ara sıra yapılan küçük aktarımlar
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'akd-' || i.anahtar, i.hesap_id,
       i.zaman + make_interval(days => uretim.ri('dg' || i.anahtar, 8, 20), hours => 5),
       'FAST', 'cikis', round(i.tutar * (0.05 + 0.10 * uretim.r('dt' || i.anahtar)), -2),
       'mobil', m.kendi_diger_banka, true
FROM uretim.isl i
JOIN uretim.m m ON m.id = i.hesap_id
WHERE i.tur = 'MAAS' AND m.aktarim_profili = 'dusuk' AND uretim.r('dp' || i.anahtar) < 0.15;

-- 7c. maaşı olmayanların gelen transferleri
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka)
SELECT 'gel-' || m.id || '-' || ma.ay_no || '-' || k, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('gg' || m.id || ma.ay_no || k, 1, 28)),
                 uretim.ri('gs' || m.id || ma.ay_no || k, 8, 21), uretim.ri('gm' || m.id || ma.ay_no || k, 0, 59)),
       CASE WHEN uretim.r('gt' || m.id || ma.ay_no || k) < 0.7 THEN 'FAST' ELSE 'EFT' END,
       'giris', 8000 + round(37000 * uretim.r('ga' || m.id || ma.ay_no || k), -2),
       'sistem', uretim.sec('gb' || m.id || ma.ay_no || k, ARRAY['B01','B02','B03','B04','B05'])
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
CROSS JOIN generate_series(1, 2) AS k
WHERE NOT m.maas_var
  AND uretim.r('gp' || m.id || ma.ay_no || k) < CASE WHEN k = 1 THEN 0.9 ELSE 0.4 END * ma.carpan;

-- 7d. açılış birikimi
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'bir-' || m.id, m.id,
       uretim.zt(m.kayit + uretim.ri('bg' || m.id, 1, 20), uretim.ri('bs' || m.id, 9, 18), 15),
       'PARA_YATIRMA', 'giris', m.birikim,
       CASE WHEN m.kanal = 'sube' THEN 'sube' ELSE 'atm' END
FROM uretim.m m
WHERE m.birikim > 0;

-- 7e. faturalar
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, talimat)
SELECT 'fat-' || m.id || '-' || ma.ay_no || '-' || k, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, 4 + k * 5 + uretim.ri('fg' || m.id || ma.ay_no || k, 0, 3)),
                 uretim.ri('fs' || m.id || ma.ay_no || k, 8, 22), uretim.ri('fm' || m.id || ma.ay_no || k, 0, 59)),
       'FATURA', 'cikis', 250 + round(2250 * power(uretim.r('fa' || m.id || ma.ay_no || k), 1.5), 2),
       CASE WHEN m.talimat AND uretim.ayin_gunu(ma.ay, 28) >= m.talimat_baslangic THEN 'sistem'
            ELSE CASE WHEN uretim.r('fk' || m.id || ma.ay_no || k) < 0.8 THEN 'mobil' ELSE 'internet' END END,
       m.talimat AND uretim.ayin_gunu(ma.ay, 28) >= m.talimat_baslangic
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
CROSS JOIN generate_series(1, 4) AS k
WHERE uretim.r('fp' || m.id || ma.ay_no || k) < CASE WHEN k <= 2 THEN 0.95 ELSE 0.45 END * ma.carpan;

-- 7f. kira ve diğer giden transferler (başkasına)
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'kir-' || m.id || '-' || ma.ay_no, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('kg' || m.id, 1, 5)), 10, uretim.ri('km' || m.id || ma.ay_no, 0, 59)),
       'FAST', 'cikis', round((8000 + 17000 * uretim.r('kt' || m.id))
                              * CASE WHEN ma.ay >= DATE '2025-10-01' THEN 1.35 ELSE 1 END, -2),
       'mobil', uretim.sec('kb' || m.id, ARRAY['B01','B02','B03','B04','B05']), false
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE m.kira_var AND uretim.r('kp' || m.id || ma.ay_no) < 0.97 * ma.carpan;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'git-' || m.id || '-' || ma.ay_no, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('og' || m.id || ma.ay_no, 1, 28)),
                 uretim.ri('os' || m.id || ma.ay_no, 9, 22), 30),
       'FAST', 'cikis', 300 + round(6000 * power(uretim.r('ot' || m.id || ma.ay_no), 2), -1),
       'mobil', uretim.sec('ob' || m.id || ma.ay_no, ARRAY['B01','B02','B03','B04','B05']), false
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE uretim.r('op' || m.id || ma.ay_no) < 0.55 * ma.carpan;

-- 7g. ATM'den para çekme
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'atm-' || m.id || '-' || ma.ay_no || '-' || k, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('cg' || m.id || ma.ay_no || k, 1, 28)),
                 uretim.ri('cs' || m.id || ma.ay_no || k, 8, 22), uretim.ri('cm' || m.id || ma.ay_no || k, 0, 59)),
       'PARA_CEKME', 'cikis', 500 + 500 * uretim.ri('ct' || m.id || ma.ay_no || k, 0, 8), 'atm'
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
CROSS JOIN generate_series(1, 3) AS k
WHERE uretim.r('cp' || m.id || ma.ay_no || k) < 0.45 * ma.carpan;

-- 7h. müşteriler arası havale (iki satır: gönderen çıkış, alıcı giriş)
CREATE TABLE uretim.hav AS
SELECT 'hav-' || m.id || '-' || ma.ay_no AS anahtar, m.id AS gonderen,
       1 + floor(2000 * uretim.r('hr' || m.id || ma.ay_no))::int AS alici,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('hg' || m.id || ma.ay_no, 1, 28)),
                 uretim.ri('hs' || m.id || ma.ay_no, 9, 22), uretim.ri('hm' || m.id || ma.ay_no, 0, 59)) AS zaman,
       500 + round(9500 * power(uretim.r('ht' || m.id || ma.ay_no), 2), -1) AS tutar
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE uretim.r('hc' || m.id) < 0.25 AND uretim.r('hp' || m.id || ma.ay_no) < 0.8 * ma.carpan;

DELETE FROM uretim.hav WHERE alici = gonderen
   OR NOT uretim.gecerli(gonderen, zaman) OR NOT uretim.gecerli(alici, zaman);

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_hesap)
SELECT anahtar || '-c', gonderen, zaman, 'HAVALE', 'cikis', tutar, 'mobil', alici FROM uretim.hav
UNION ALL
SELECT anahtar || '-g', alici, zaman, 'HAVALE', 'giris', tutar, 'sistem', gonderen FROM uretim.hav;

-- 7i. vadeli hesaplar: açılış (yarısı kendi vadesiz hesabından havale) ve aylık faiz
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'vdy-' || h.hesap_id, h.musteri_id, uretim.zt(h.acilis - 1, 11, 0), 'PARA_YATIRMA', 'giris',
       20000 + round(480000 * power(uretim.r('vt' || h.hesap_id), 2), -3),
       CASE WHEN uretim.r('vk2' || h.hesap_id) < 0.5 THEN 'sube' ELSE 'atm' END
FROM uretim.h h
WHERE h.tur = 'vadeli' AND uretim.r('vh' || h.hesap_id) < 0.5;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_hesap)
SELECT 'vdh-' || h.hesap_id || '-c', h.musteri_id, uretim.zt(h.acilis, 12, 0), 'HAVALE', 'cikis',
       20000 + round(480000 * power(uretim.r('vt' || h.hesap_id), 2), -3), 'mobil', h.hesap_id
FROM uretim.h h WHERE h.tur = 'vadeli' AND uretim.r('vh' || h.hesap_id) < 0.5
UNION ALL
SELECT 'vdh-' || h.hesap_id || '-g', h.hesap_id, uretim.zt(h.acilis, 12, 0), 'HAVALE', 'giris',
       20000 + round(480000 * power(uretim.r('vt' || h.hesap_id), 2), -3), 'sistem', h.musteri_id
FROM uretim.h h WHERE h.tur = 'vadeli' AND uretim.r('vh' || h.hesap_id) < 0.5;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'vdp-' || h.hesap_id, h.hesap_id, uretim.zt(h.acilis, 12, 5), 'PARA_YATIRMA', 'giris',
       20000 + round(480000 * power(uretim.r('vt' || h.hesap_id), 2), -3),
       CASE WHEN uretim.r('vk2' || h.hesap_id) < 0.5 THEN 'sube' ELSE 'mobil' END
FROM uretim.h h WHERE h.tur = 'vadeli' AND uretim.r('vh' || h.hesap_id) >= 0.5;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'faiz-' || h.hesap_id || '-' || a.ay_no, h.hesap_id,
       uretim.zt((a.ay + INTERVAL '1 month - 1 day')::date, 23, 50), 'FAIZ', 'giris',
       round((20000 + round(480000 * power(uretim.r('vt' || h.hesap_id), 2), -3)) * h.faiz / 1200, 2),
       'sistem'
FROM uretim.h h
JOIN uretim.ay a ON a.ay >= date_trunc('month', h.acilis)
                AND (a.ay + INTERVAL '1 month - 1 day')::date > h.acilis
                AND (a.ay + INTERVAL '1 month - 1 day')::date <= COALESCE(h.kapanis, DATE '2026-09-30')
WHERE h.tur = 'vadeli';

-- vadesi bitip kapanan vadeli hesabın parası ana hesaba döner
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_hesap)
SELECT 'vdk-' || h.hesap_id || '-c', h.hesap_id, uretim.zt(h.kapanis, 10, 0), 'HAVALE', 'cikis', b.bakiye, 'sistem', h.musteri_id
FROM uretim.h h
CROSS JOIN LATERAL (SELECT sum(CASE WHEN i.yon = 'giris' THEN i.tutar ELSE -i.tutar END) AS bakiye
                    FROM uretim.isl i WHERE i.hesap_id = h.hesap_id) b
WHERE h.tur = 'vadeli' AND h.kapanis IS NOT NULL AND b.bakiye > 0
  AND EXISTS (SELECT 1 FROM uretim.m m WHERE m.id = h.musteri_id AND m.kapanis IS NULL)
UNION ALL
SELECT 'vdk-' || h.hesap_id || '-g', h.musteri_id, uretim.zt(h.kapanis, 10, 0), 'HAVALE', 'giris', b.bakiye, 'sistem', h.hesap_id
FROM uretim.h h
CROSS JOIN LATERAL (SELECT sum(CASE WHEN i.yon = 'giris' THEN i.tutar ELSE -i.tutar END) AS bakiye
                    FROM uretim.isl i WHERE i.hesap_id = h.hesap_id) b
WHERE h.tur = 'vadeli' AND h.kapanis IS NOT NULL AND b.bakiye > 0
  AND EXISTS (SELECT 1 FROM uretim.m m WHERE m.id = h.musteri_id AND m.kapanis IS NULL);

-- 7j. döviz hesaplarına yatırma
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'dvz-' || h.hesap_id || '-' || a.ay_no, h.hesap_id,
       uretim.zt(uretim.ayin_gunu(a.ay, uretim.ri('dzg' || h.hesap_id || a.ay_no, 1, 28)), 13, 0),
       'PARA_YATIRMA', 'giris', 300 + round(9700 * power(uretim.r('dzt' || h.hesap_id || a.ay_no), 2), -1),
       'mobil'
FROM uretim.h h
JOIN uretim.ay a ON a.ay >= date_trunc('month', h.acilis)
WHERE h.rol = 'doviz'
  AND uretim.r('dzp' || h.hesap_id || a.ay_no)
      < CASE WHEN a.ay IN (DATE '2025-03-01', DATE '2025-04-01') THEN 0.75 ELSE 0.22 END;

DELETE FROM uretim.isl WHERE anahtar LIKE 'dvz-%' AND NOT uretim.gecerli(hesap_id, zaman);

-- 7k. rakip bankaya kart borcu ve kredi taksiti ödemeleri
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka)
SELECT 'rkk-' || m.id || '-' || ma.ay_no, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('rkg' || m.id, 20, 27)), uretim.ri('rks' || m.id || ma.ay_no, 9, 22), 10),
       'KART_BORCU_DIS', 'cikis', round(m.rakip_kart_tutari * (0.7 + 0.6 * uretim.r('rka' || m.id || ma.ay_no)), 2),
       'mobil', m.rakip_kart_bankasi
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE m.rakip_kart_bankasi IS NOT NULL
  AND ma.ay >= date_trunc('month', m.kayit + 30)
  AND uretim.r('rkp' || m.id || ma.ay_no) < 0.92 * ma.carpan;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka)
SELECT 'rkr-' || m.id || '-' || ma.ay_no, m.id,
       uretim.zt(uretim.ayin_gunu(ma.ay, uretim.ri('rrg' || m.id, 10, 15)), 11, 0),
       'KREDI_TAKSIT_DIS', 'cikis', m.rakip_kredi_tutari, 'mobil', m.rakip_kredi_bankasi
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
WHERE m.rakip_kredi_bankasi IS NOT NULL
  AND ma.ay >= date_trunc('month', m.kayit + 20)
  AND uretim.r('rrp' || m.id || ma.ay_no) < 0.97 * GREATEST(ma.carpan, 0.5);

DELETE FROM uretim.isl WHERE NOT uretim.gecerli(hesap_id, zaman);

-- ---------------------------------------------------------------------
-- 8. Kartlar
-- ---------------------------------------------------------------------
INSERT INTO kartlar (kart_id, musteri_id, hesap_id, kart_turu, kart_limiti, basvuru_tarihi,
                     aktivasyon_tarihi, durum, kapanis_tarihi)
OVERRIDING SYSTEM VALUE
SELECT m.id, m.id, m.id, 'banka', NULL, m.kayit,
       CASE WHEN m.bk_aktivasyon <= COALESCE(m.kapanis, DATE '2026-09-30') THEN m.bk_aktivasyon END,
       CASE WHEN m.kapanis IS NULL THEN 'acik' ELSE 'kapali' END, m.kapanis
FROM uretim.m m WHERE m.banka_karti
UNION ALL
SELECT 2000 + m.id, m.id, m.id, 'kredi',
       CASE WHEN m.kk_limit_artis <= DATE '2026-09-30' THEN m.kk_limit * 1.5 ELSE m.kk_limit END,
       m.kk_basvuru,
       CASE WHEN m.kk_aktivasyon <= COALESCE(m.kapanis, DATE '2026-09-30') THEN m.kk_aktivasyon END,
       CASE WHEN m.kapanis IS NULL THEN 'acik' ELSE 'kapali' END, m.kapanis
FROM uretim.m m
WHERE m.kredi_karti AND m.kk_basvuru <= COALESCE(m.kapanis - 10, DATE '2026-09-20')
ORDER BY 1;

SELECT setval(pg_get_serial_sequence('kartlar', 'kart_id'), (SELECT max(kart_id) FROM kartlar));

-- ---------------------------------------------------------------------
-- 9. Kampanyalar ve hedef / kontrol grupları
-- ---------------------------------------------------------------------
CREATE TABLE uretim.kmp (kampanya_id int, ad text, kategori text, oran numeric,
                         bas date, bit date, etki numeric, sonra numeric);
INSERT INTO uretim.kmp VALUES
    (1, 'Market alışverişine %0,5 puan',  'MARKET',     0.5, '2025-03-01', '2025-03-31', 0.45, -0.05),
    (2, 'Okula dönüş: eğitimde %1 puan',  'EGITIM',     1.0, '2025-09-01', '2025-09-30', 0.30, -0.10),
    (3, 'Yaz tatili: seyahatte %2 puan',  'SEYAHAT',    2.0, '2025-06-15', '2025-08-15', 0.05,  0.00),
    (4, 'Elektronikte %5 iade',           'ELEKTRONIK', 5.0, '2025-11-10', '2025-11-30', 1.20, -0.60),
    (5, 'Akaryakıtta %1 puan',            'AKARYAKIT',  1.0, '2026-01-01', '2026-01-31', 0.20, -0.05),
    (6, 'Restoranlarda %3 puan',          'RESTORAN',   3.0, '2026-04-01', '2026-04-30', 0.60, -0.15);

INSERT INTO kampanyalar (kampanya_id, kampanya_adi, kategori_kodu, indirim_orani, baslangic, bitis)
OVERRIDING SYSTEM VALUE
SELECT kampanya_id, ad, kategori, oran, bas, bit FROM uretim.kmp ORDER BY kampanya_id;
SELECT setval(pg_get_serial_sequence('kampanyalar', 'kampanya_id'), 6);

INSERT INTO kampanya_hedefleri (kampanya_id, musteri_id, grup, atama_tarihi)
SELECT k.kampanya_id, m.id,
       CASE WHEN uretim.r('kg2' || k.kampanya_id || m.id) < 0.67 THEN 'hedef' ELSE 'kontrol' END,
       k.bas - 2
FROM uretim.kmp k
JOIN uretim.m m ON m.kayit <= k.bas - 45
               AND (m.kapanis IS NULL OR m.kapanis > k.bit + 30)
               AND (m.bk_aktivasyon <= k.bas - 10 OR m.kk_aktivasyon <= k.bas - 10)
               AND (m.churn_baslangic IS NULL OR m.churn_baslangic > k.bit + 30)
WHERE uretim.r('ks' || k.kampanya_id || m.id) < 0.55
ORDER BY k.kampanya_id, m.id;

-- ---------------------------------------------------------------------
-- 10. Kart harcamaları
-- ---------------------------------------------------------------------
-- kategori ağırlıkları ve çarpanlar
CREATE TABLE uretim.kat (kategori text, tutar numeric, aylik numeric);
INSERT INTO uretim.kat VALUES
    ('MARKET', 650, 3.2), ('AKARYAKIT', 1400, 1.2), ('ETICARET', 900, 1.4), ('RESTORAN', 550, 1.5),
    ('SEYAHAT', 3800, 0.15), ('GIYIM', 1300, 0.45), ('ELEKTRONIK', 4200, 0.12),
    ('EGITIM', 1800, 0.10), ('SAGLIK', 700, 0.35);

CREATE TABLE uretim.yas_kat (yas_grubu text, kategori text, carpan numeric);
INSERT INTO uretim.yas_kat VALUES
    ('18-25','MARKET',0.7),('18-25','AKARYAKIT',0.4),('18-25','ETICARET',2.2),('18-25','RESTORAN',1.8),
    ('18-25','SEYAHAT',0.8),('18-25','GIYIM',1.8),('18-25','ELEKTRONIK',1.5),('18-25','EGITIM',1.4),('18-25','SAGLIK',0.4),
    ('26-35','MARKET',0.9),('26-35','AKARYAKIT',1.0),('26-35','ETICARET',1.6),('26-35','RESTORAN',1.7),
    ('26-35','SEYAHAT',1.6),('26-35','GIYIM',1.3),('26-35','ELEKTRONIK',1.2),('26-35','EGITIM',0.7),('26-35','SAGLIK',0.7),
    ('36-50','MARKET',1.3),('36-50','AKARYAKIT',1.5),('36-50','ETICARET',0.9),('36-50','RESTORAN',0.8),
    ('36-50','SEYAHAT',1.1),('36-50','GIYIM',0.9),('36-50','ELEKTRONIK',1.0),('36-50','EGITIM',1.9),('36-50','SAGLIK',1.1),
    ('51+','MARKET',1.5),('51+','AKARYAKIT',1.0),('51+','ETICARET',0.4),('51+','RESTORAN',0.6),
    ('51+','SEYAHAT',0.9),('51+','GIYIM',0.6),('51+','ELEKTRONIK',0.6),('51+','EGITIM',0.3),('51+','SAGLIK',2.4);

CREATE TABLE uretim.mevsim (kategori text, ay int, carpan numeric);
INSERT INTO uretim.mevsim VALUES
    ('SEYAHAT',6,2.0),('SEYAHAT',7,2.6),('SEYAHAT',8,2.4),('SEYAHAT',12,1.3),('SEYAHAT',1,0.6),('SEYAHAT',2,0.6),
    ('EGITIM',9,3.0),('EGITIM',10,1.4),('EGITIM',1,1.4),('EGITIM',7,0.4),
    ('GIYIM',11,1.9),('GIYIM',12,1.5),('GIYIM',3,1.2),('GIYIM',4,1.2),('GIYIM',1,0.8),
    ('ELEKTRONIK',11,1.8),('ELEKTRONIK',12,1.3),
    ('RESTORAN',12,1.3),('RESTORAN',7,1.2),('RESTORAN',8,1.2),
    ('AKARYAKIT',7,1.3),('AKARYAKIT',8,1.3);

-- aday harcamalar: her müşteri, ay ve kategori için 6 aday
CREATE TABLE uretim.hc AS
WITH aday AS (
    SELECT m.id, ma.ay, ma.ay_no, ma.carpan, k.kategori, k.tutar AS ort_tutar, k.aylik,
           yk.carpan AS yas_carpan, COALESCE(mv.carpan, 1) AS mevsim_carpan, s AS sira,
           uretim.ayin_gunu(ma.ay, uretim.ri('hd' || m.id || ma.ay_no || k.kategori || s, 1, 31)) AS gun
    FROM uretim.m m
    JOIN uretim.ma ma ON ma.musteri_id = m.id
    CROSS JOIN uretim.kat k
    JOIN uretim.yas_kat yk ON yk.yas_grubu = m.yas_grubu AND yk.kategori = k.kategori
    LEFT JOIN uretim.mevsim mv ON mv.kategori = k.kategori AND mv.ay = EXTRACT(MONTH FROM ma.ay)
    CROSS JOIN generate_series(1, 6) AS s
    WHERE m.bk_aktivasyon IS NOT NULL OR m.kk_aktivasyon IS NOT NULL
)
SELECT a.*,
       kh.grup, km.kampanya_id, km.oran,
       CASE WHEN kh.grup = 'hedef' AND a.gun BETWEEN km.bas AND km.bit THEN 1 + km.etki
            WHEN kh.grup = 'hedef' AND a.gun BETWEEN km.bit + 1 AND km.bit + 30 THEN 1 + km.sonra
            ELSE 1 END AS kampanya_carpan
FROM aday a
LEFT JOIN uretim.kmp km ON km.kategori = a.kategori
                       AND a.gun BETWEEN km.bas - 40 AND km.bit + 40
LEFT JOIN kampanya_hedefleri kh ON kh.kampanya_id = km.kampanya_id AND kh.musteri_id = a.id;

CREATE TABLE uretim.harc AS
SELECT 'kh-' || h.id || '-' || h.ay_no || '-' || h.kategori || '-' || h.sira AS anahtar,
       h.id AS musteri_id, h.kategori, h.gun,
       uretim.zt(h.gun, uretim.ri('hs' || h.id || h.ay_no || h.kategori || h.sira, 8, 23),
                 uretim.ri('hm' || h.id || h.ay_no || h.kategori || h.sira, 0, 59)) AS zaman,
       round(h.ort_tutar * (0.3 + 1.4 * power(uretim.r('ht' || h.id || h.ay_no || h.kategori || h.sira), 1.3)), 2) AS tutar,
       CASE WHEN h.kampanya_carpan <> 1 OR (h.grup = 'hedef' AND h.gun BETWEEN km.bas AND km.bit)
            THEN h.kampanya_id END AS kampanya_aday,
       h.oran
FROM uretim.hc h
LEFT JOIN uretim.kmp km ON km.kampanya_id = h.kampanya_id
WHERE uretim.r('hp' || h.id || h.ay_no || h.kategori || h.sira)
      < h.aylik * h.yas_carpan * h.mevsim_carpan * h.kampanya_carpan * h.carpan / 6.0;

-- kart seçimi: harcama günü aktif olan kart
ALTER TABLE uretim.harc ADD COLUMN kart_id int, ADD COLUMN kart_turu text;
UPDATE uretim.harc x SET
    kart_id = CASE
        WHEN m.kk_aktivasyon <= x.gun AND (m.bk_aktivasyon IS NULL OR m.bk_aktivasyon > x.gun
             OR uretim.r('kc' || x.anahtar) < CASE WHEN m.stres THEN 0.85 ELSE 0.55 END)
             AND EXISTS (SELECT 1 FROM kartlar c WHERE c.kart_id = 2000 + m.id) THEN 2000 + m.id
        WHEN m.bk_aktivasyon <= x.gun THEN m.id END
FROM uretim.m m
WHERE m.id = x.musteri_id;
DELETE FROM uretim.harc WHERE kart_id IS NULL OR gun > COALESCE((SELECT kapanis FROM uretim.m WHERE id = musteri_id), DATE '2026-09-30');
UPDATE uretim.harc SET kart_turu = CASE WHEN kart_id > 2000 THEN 'kredi' ELSE 'banka' END;

-- kredi kartı tutarlarının ayarlanması
UPDATE uretim.harc x SET
    tutar = round(x.tutar * GREATEST(0.4, m.kk_limit * m.kk_kullanim / 6500.0), 2)
FROM uretim.m m
WHERE m.id = x.musteri_id AND x.kart_turu = 'kredi';

-- banka kartı harcamaları hesap defterine de çıkış olarak yazılır
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT x.anahtar, x.musteri_id, x.zaman, 'KART_HARCAMA', 'cikis', x.tutar, 'mobil'
FROM uretim.harc x
WHERE x.kart_turu = 'banka';

-- ---------------------------------------------------------------------
-- 11. Kredi kartı ekstreleri ve ödemeleri
-- ---------------------------------------------------------------------
CREATE TABLE uretim.eks (kart_id int, donem date, kesim date, son_odeme date, limit_ numeric,
                         borc numeric, asgari numeric, odenen numeric, asgari_tarih date, odeme_tarihi date);

DO $$
DECLARE
    k record;
    a record;
    devir numeric;
    harcama numeric;
    borc numeric;
    asgari numeric;
    odenen numeric;
    lim numeric;
    asg_tarih date;
    od_tarih date;
    gec boolean;
    anahtar text;
BEGIN
    FOR k IN SELECT c.kart_id, m.id, m.stres, m.kk_limit, m.kk_limit_artis, m.kapanis, c.aktivasyon_tarihi
             FROM kartlar c JOIN uretim.m m ON m.id = c.musteri_id
             WHERE c.kart_turu = 'kredi' AND c.aktivasyon_tarihi IS NOT NULL
             ORDER BY c.kart_id
    LOOP
        devir := 0;
        FOR a IN SELECT ay, ay_no FROM uretim.ay
                 WHERE ay >= date_trunc('month', k.aktivasyon_tarihi)
                   AND (k.kapanis IS NULL OR ay < date_trunc('month', k.kapanis))
                 ORDER BY ay
        LOOP
            SELECT COALESCE(sum(x.tutar), 0) INTO harcama
            FROM uretim.harc x WHERE x.kart_id = k.kart_id AND date_trunc('month', x.gun) = a.ay;
            lim := CASE WHEN k.kk_limit_artis IS NOT NULL AND k.kk_limit_artis <= a.ay
                        THEN k.kk_limit * 1.5 ELSE k.kk_limit END;
            borc := round(devir + harcama, 2);
            asgari := round(borc * 0.20, 2);
            anahtar := k.kart_id || '-' || a.ay_no;
            gec := uretim.r('eg' || anahtar) <
                   CASE WHEN k.stres AND borc / lim >= 0.8 THEN 0.35
                        WHEN k.stres THEN 0.12
                        WHEN borc / lim >= 0.8 THEN 0.05
                        ELSE 0.01 END;
            IF borc = 0 THEN
                odenen := 0; asg_tarih := (a.ay + INTERVAL '1 month - 1 day')::date; od_tarih := NULL;
            ELSIF NOT gec THEN
                IF uretim.r('ef' || anahtar) < (CASE WHEN k.stres THEN 0.25 ELSE 0.75 END) THEN
                    odenen := borc;
                ELSE
                    odenen := round(asgari + (borc - asgari) * 0.5 * uretim.r('ep' || anahtar), 2);
                END IF;
                od_tarih := (a.ay + INTERVAL '1 month - 1 day')::date + 10 - uretim.ri('ed' || anahtar, 0, 8);
                asg_tarih := od_tarih;
            ELSE
                IF uretim.r('el' || anahtar) < 0.5 THEN
                    odenen := asgari;
                    od_tarih := (a.ay + INTERVAL '1 month - 1 day')::date + 10
                                + CASE WHEN k.stres THEN uretim.ri('eld' || anahtar, 15, 70)
                                       ELSE uretim.ri('eld' || anahtar, 3, 20) END;
                    asg_tarih := od_tarih;
                ELSE
                    odenen := 0; od_tarih := NULL; asg_tarih := NULL;
                END IF;
            END IF;
            -- rapor tarihinden sonra olan ödeme henüz yapılmamıştır
            IF od_tarih > DATE '2026-09-30' THEN
                odenen := 0; od_tarih := NULL; asg_tarih := NULL;
            END IF;
            INSERT INTO uretim.eks VALUES (k.kart_id, a.ay, (a.ay + INTERVAL '1 month - 1 day')::date,
                (a.ay + INTERVAL '1 month - 1 day')::date + 10, lim, borc, asgari, odenen, asg_tarih, od_tarih);
            devir := GREATEST(borc - odenen, 0);
        END LOOP;
    END LOOP;
END $$;

INSERT INTO kart_ekstreleri (kart_id, donem, kesim_tarihi, son_odeme_tarihi, donem_limiti, ekstre_borcu,
                             asgari_tutar, odenen_tutar, asgari_odeme_tarihi)
SELECT kart_id, donem, kesim, son_odeme, limit_, borc, asgari, odenen, asgari_tarih
FROM uretim.eks
ORDER BY kart_id, donem;

-- ekstre ödemeleri hesap defterine Nova kart borcu ödemesi olarak yazılır
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'ekd-' || e.kart_id || '-' || to_char(e.donem, 'YYYYMM'), c.hesap_id,
       uretim.zt(e.odeme_tarihi, uretim.ri('eks' || e.kart_id || e.donem, 9, 22), 0),
       'KART_BORCU_IC', 'cikis', e.odenen,
       CASE WHEN uretim.r('ekk' || e.kart_id || e.donem) < 0.85 THEN 'mobil' ELSE 'internet' END
FROM uretim.eks e
JOIN kartlar c ON c.kart_id = e.kart_id
WHERE e.odenen > 0 AND e.odeme_tarihi IS NOT NULL;

DELETE FROM uretim.isl WHERE anahtar LIKE 'ekd-%' AND NOT uretim.gecerli(hesap_id, zaman);

-- ---------------------------------------------------------------------
-- 12. Ek transferler
-- ---------------------------------------------------------------------
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'tas-' || m.id, m.id, uretim.zt(m.churn_baslangic + uretim.ri('tg' || m.id, 60, 120), 14, 0),
       'EFT', 'cikis', round(b.bakiye * 0.9, -2), 'mobil', m.kendi_diger_banka, true
FROM uretim.m m
CROSS JOIN LATERAL (SELECT sum(CASE WHEN i.yon = 'giris' THEN i.tutar ELSE -i.tutar END) AS bakiye
                    FROM uretim.isl i
                    WHERE i.hesap_id = m.id
                      AND i.zaman < uretim.zt(m.churn_baslangic + uretim.ri('tg' || m.id, 60, 120), 14, 0)) b
WHERE m.churn_baslangic IS NOT NULL AND uretim.r('tp' || m.id) < 0.4 AND b.bakiye > 1000
  AND m.churn_baslangic + uretim.ri('tg' || m.id, 60, 120) <= DATE '2026-09-30';

-- ---------------------------------------------------------------------
-- 13. Ek işlemler
-- ---------------------------------------------------------------------
CREATE TABLE uretim.ozel (id int, tip text);
INSERT INTO uretim.ozel
SELECT id, 'g' FROM (SELECT id FROM uretim.m WHERE kayit BETWEEN DATE '2026-01-01' AND DATE '2026-08-15'
                     AND kapanis IS NULL AND churn_baslangic IS NULL ORDER BY uretim.r('oz1' || id) LIMIT 4) a
UNION ALL
SELECT id, 'y' FROM (SELECT id FROM uretim.m WHERE kayit < DATE '2025-12-01' AND kapanis IS NULL
                     AND churn_baslangic IS NULL ORDER BY uretim.r('oz2' || id) LIMIT 5) b
UNION ALL
SELECT id, 'c' FROM (SELECT id FROM uretim.m WHERE kayit < DATE '2025-12-01' AND kapanis IS NULL
                     AND churn_baslangic IS NULL ORDER BY uretim.r('oz3' || id) LIMIT 3) c;
DELETE FROM uretim.ozel a USING uretim.ozel b WHERE a.id = b.id AND a.tip > b.tip;

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka)
SELECT 'ozg-' || o.id, o.id, uretim.zt(m.kayit + uretim.ri('ozd' || o.id, 3, 20), 10, 5),
       'EFT', 'giris', 150000 + round(150000 * uretim.r('ozt' || o.id), -3), 'sistem',
       uretim.sec('ozb' || o.id, ARRAY['B01','B02','B03','B04','B05'])
FROM uretim.ozel o JOIN uretim.m m ON m.id = o.id WHERE o.tip = 'g';

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'ozc-' || o.id || '-' || s, o.id,
       uretim.zt(m.kayit + uretim.ri('ozd' || o.id, 3, 20), 10, 5) + make_interval(mins => 15 + s * 25),
       'EFT', 'cikis', round(i.tutar * (0.92 / 4) * (0.85 + 0.3 * uretim.r('ozp' || o.id || s)), -2), 'mobil',
       (ARRAY['B01','B02','B03','B04','B05'])[1 + (o.id + s) % 5], false
FROM uretim.ozel o
JOIN uretim.m m ON m.id = o.id
JOIN uretim.isl i ON i.anahtar = 'ozg-' || o.id
CROSS JOIN generate_series(1, 4) AS s
WHERE o.tip = 'g';

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_banka, kendi)
SELECT 'ozy-' || o.id || '-' || t || '-' || s, o.id,
       uretim.zt(DATE '2025-12-01' + t * 90 + uretim.ri('oyg' || o.id || t, 0, 20) + s * 2,
                 uretim.ri('oys' || o.id || t || s, 10, 17), 0),
       CASE WHEN s % 2 = 0 THEN 'PARA_YATIRMA' ELSE 'EFT' END,
       CASE WHEN s % 2 = 0 THEN 'giris' ELSE 'cikis' END,
       91000 + round(8900 * uretim.r('oyt' || o.id || t || s), -1),
       CASE WHEN s % 2 = 0 THEN 'sube' ELSE 'mobil' END,
       CASE WHEN s % 2 = 0 THEN NULL ELSE uretim.sec('oyb' || o.id || s, ARRAY['B01','B03','B05']) END,
       CASE WHEN s % 2 = 0 THEN NULL ELSE false END
FROM uretim.ozel o
CROSS JOIN generate_series(0, 2) AS t
CROSS JOIN generate_series(1, 6) AS s
WHERE o.tip = 'y';

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'ozn-' || o.id || '-' || g || '-' || s, o.id,
       uretim.zt(DATE '2026-02-01' + g * 40 + uretim.ri('ong' || o.id || g, 0, 25), 2, 5 + s * 12),
       'PARA_CEKME', 'cikis', 20000 + 1000 * uretim.ri('ont' || o.id || g || s, 0, 15), 'atm'
FROM uretim.ozel o
CROSS JOIN generate_series(0, 2) AS g
CROSS JOIN generate_series(1, 3) AS s
WHERE o.tip = 'c';

INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal)
SELECT 'ozb-' || o.id, o.id, uretim.zt(DATE '2026-01-20', 11, 0), 'PARA_YATIRMA', 'giris', 250000, 'sube'
FROM uretim.ozel o WHERE o.tip IN ('y', 'c');

-- 13b. Vadesiz hesaplarda bakiye dengelemesi
INSERT INTO uretim.isl (anahtar, hesap_id, zaman, tur, yon, tutar, kanal, karsi_hesap, karsi_banka, kendi)
WITH sirali AS (
    SELECT i.hesap_id, i.zaman,
           sum(CASE i.yon WHEN 'giris' THEN i.tutar ELSE -i.tutar END)
               OVER (PARTITION BY i.hesap_id ORDER BY i.zaman, i.anahtar) AS bakiye
    FROM uretim.isl i
    JOIN uretim.h h ON h.hesap_id = i.hesap_id
    WHERE h.rol = 'ana'
), gerekli AS (
    SELECT hesap_id, zaman,
           GREATEST(0, -min(bakiye) OVER (PARTITION BY hesap_id ORDER BY zaman
                                         ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)) AS f
    FROM sirali
), aylik AS (
    SELECT hesap_id, date_trunc('month', zaman AT TIME ZONE 'Europe/Istanbul')::date AS ay,
           min(zaman) AS ilk_zaman, max(f) AS f_ay
    FROM gerekli GROUP BY 1, 2
), artis AS (
    SELECT hesap_id, ay, ilk_zaman,
           f_ay - COALESCE(lag(f_ay) OVER (PARTITION BY hesap_id ORDER BY ay), 0) AS fark
    FROM aylik
)
SELECT 'fon-' || a.hesap_id || '-' || a.ay, a.hesap_id, a.ilk_zaman - INTERVAL '1 minute',
       CASE WHEN ceil(a.fark / 1000) * 1000 + 1000 <= 50000 THEN 'FAST' ELSE 'EFT' END,
       'giris', ceil(a.fark / 1000) * 1000 + 1000, 'sistem', NULL, m.kendi_diger_banka, true
FROM artis a
JOIN uretim.m m ON m.id = a.hesap_id
WHERE a.fark > 0;

-- ---------------------------------------------------------------------
-- 14. Hesap defterine yazma (zaman sırasıyla numaralanır)
-- ---------------------------------------------------------------------
CREATE TABLE uretim.isl_no AS
SELECT anahtar, row_number() OVER (ORDER BY zaman, anahtar) AS islem_id FROM uretim.isl;

INSERT INTO islemler (islem_id, hesap_id, islem_zamani, islem_turu_kodu, yon, tutar, kanal,
                      karsi_hesap_id, karsi_banka_kodu, kendi_hesabina, otomatik_talimat)
OVERRIDING SYSTEM VALUE
SELECT n.islem_id, i.hesap_id, i.zaman, i.tur, i.yon, i.tutar, i.kanal,
       i.karsi_hesap, i.karsi_banka, i.kendi, i.talimat
FROM uretim.isl i JOIN uretim.isl_no n USING (anahtar)
ORDER BY n.islem_id;

INSERT INTO kart_harcamalari (kart_id, harcama_zamani, tutar, kategori_kodu, kampanya_id, indirim_tutari,
                              taksit_sayisi, uye_isyeri_komisyonu, islem_id)
SELECT x.kart_id, x.zaman, x.tutar, x.kategori,
       x.kampanya_aday,
       CASE WHEN x.kampanya_aday IS NOT NULL THEN round(x.tutar * x.oran / 100, 2) ELSE 0 END,
       CASE WHEN x.kart_turu = 'kredi' AND x.kategori IN ('ELEKTRONIK', 'GIYIM', 'SEYAHAT')
                 AND uretim.r('tk' || x.anahtar) < 0.4 THEN uretim.ri('tks' || x.anahtar, 2, 9) ELSE 1 END,
       round(x.tutar * CASE WHEN x.kart_turu = 'banka' THEN 0.009
                            WHEN x.kategori IN ('ELEKTRONIK', 'GIYIM', 'SEYAHAT')
                                 AND uretim.r('tk' || x.anahtar) < 0.4 THEN 0.022
                            ELSE 0.017 END, 2),
       n.islem_id
FROM uretim.harc x
LEFT JOIN uretim.isl_no n ON n.anahtar = x.anahtar AND x.kart_turu = 'banka'
ORDER BY x.zaman, x.anahtar;

-- kampanyalı olmayan harcamalarda kampanya bilgisi boş kalır
UPDATE kart_harcamalari h SET kampanya_id = NULL, indirim_tutari = 0
FROM kampanyalar k
WHERE h.kampanya_id = k.kampanya_id
  AND NOT (h.harcama_zamani::date BETWEEN k.baslangic AND k.bitis);

-- ---------------------------------------------------------------------
-- 15. Dijital aktivite (uygulama girişleri)
-- ---------------------------------------------------------------------
INSERT INTO dijital_aktivite (musteri_id, tarih, giris_sayisi)
SELECT m.id, g.tarih, 1 + floor(4 * power(uretim.r('dx' || m.id || g.tarih), 2))::int
FROM uretim.m m
JOIN uretim.ma ma ON ma.musteri_id = m.id
JOIN uretim.gun g ON date_trunc('month', g.tarih) = ma.ay AND g.tarih >= m.kayit
                 AND g.tarih <= COALESCE(m.kapanis, DATE '2026-09-30')
WHERE uretim.r('dp' || m.id || g.tarih)
      < (0.08 + CASE WHEN m.talimat THEN 0.12 ELSE 0 END
              + CASE WHEN m.aktarim_profili IN ('dusuk') THEN 0.15 ELSE 0 END
              + CASE WHEN m.kredi_karti THEN 0.08 ELSE 0 END
              + CASE WHEN m.maas_var THEN 0.07 ELSE 0 END
              + 0.25 * uretim.r('dl' || m.id)) * ma.carpan
ORDER BY m.id, g.tarih;

-- ---------------------------------------------------------------------
-- 16. Krediler ve taksitleri
-- ---------------------------------------------------------------------
INSERT INTO krediler (kredi_id, musteri_id, hesap_id, kredi_turu, anapara, faiz_orani, vade_ay,
                      kullandirim_tarihi, durum)
OVERRIDING SYSTEM VALUE
SELECT row_number() OVER (ORDER BY m.id), m.id, m.id,
       t.tur, t.anapara, t.faiz, t.vade, t.tarih,
       CASE WHEN t.tarih + make_interval(months => t.vade) <= DATE '2026-09-30' THEN 'kapali' ELSE 'acik' END
FROM uretim.m m
CROSS JOIN LATERAL (
    SELECT CASE WHEN uretim.r('kt1' || m.id) < 0.65 THEN 'ihtiyac'
                WHEN uretim.r('kt1' || m.id) < 0.90 THEN 'tasit' ELSE 'konut' END AS tur,
           m.kayit + uretim.ri('kd' || m.id, 30, 400) AS tarih
) t0
CROSS JOIN LATERAL (
    SELECT t0.tur, t0.tarih,
           CASE t0.tur WHEN 'ihtiyac' THEN 20000 + round(180000 * uretim.r('ka' || m.id), -3)
                       WHEN 'tasit' THEN 300000 + round(900000 * uretim.r('ka' || m.id), -3)
                       ELSE 1500000 + round(3500000 * uretim.r('ka' || m.id), -3) END AS anapara,
           round(r.yillik_oran + CASE t0.tur WHEN 'ihtiyac' THEN 18 WHEN 'tasit' THEN 10 ELSE 4 END, 2) AS faiz,
           CASE t0.tur WHEN 'ihtiyac' THEN (ARRAY[12, 24, 36])[uretim.ri('kv' || m.id, 1, 3)]
                       WHEN 'tasit' THEN (ARRAY[24, 36, 48])[uretim.ri('kv' || m.id, 1, 3)]
                       ELSE 120 END AS vade
    FROM referans_faizler r WHERE r.ay = date_trunc('month', t0.tarih)::date
) t
WHERE uretim.r('kr' || m.id) < 0.20 AND m.kapanis IS NULL AND t0.tarih <= DATE '2026-08-31';

SELECT setval(pg_get_serial_sequence('krediler', 'kredi_id'), (SELECT max(kredi_id) FROM krediler));

INSERT INTO kredi_taksitleri (kredi_id, taksit_no, vade_tarihi, anapara_tutari, faiz_tutari, odeme_tarihi)
SELECT k.kredi_id, n, (k.kullandirim_tarihi + make_interval(months => n))::date,
       round(k.anapara / k.vade_ay, 2),
       round((k.anapara - k.anapara / k.vade_ay * (n - 1)) * k.faiz_orani / 1200, 2),
       CASE WHEN (k.kullandirim_tarihi + make_interval(months => n))::date > DATE '2026-09-30' THEN NULL
            WHEN m.stres AND uretim.r('kg' || k.kredi_id || n) < 0.25 THEN
                 CASE WHEN uretim.r('kgo' || k.kredi_id || n) < 0.5
                      THEN (k.kullandirim_tarihi + make_interval(months => n))::date + uretim.ri('kgd' || k.kredi_id || n, 10, 95)
                      END
            ELSE (k.kullandirim_tarihi + make_interval(months => n))::date - uretim.ri('kgd' || k.kredi_id || n, 0, 3) END
FROM krediler k
JOIN uretim.m m ON m.id = k.musteri_id
CROSS JOIN generate_series(1, k.vade_ay) AS n;

UPDATE kredi_taksitleri SET odeme_tarihi = NULL WHERE odeme_tarihi > DATE '2026-09-30';

-- ---------------------------------------------------------------------
-- 17. Son düzenlemeler
-- ---------------------------------------------------------------------
SELECT setval(pg_get_serial_sequence('islemler', 'islem_id'), (SELECT max(islem_id) FROM islemler));

INSERT INTO islemler (hesap_id, islem_zamani, islem_turu_kodu, yon, tutar, kanal,
                      karsi_hesap_id, karsi_banka_kodu, kendi_hesabina, otomatik_talimat)
SELECT hesap_id, islem_zamani, islem_turu_kodu, yon, tutar, kanal,
       karsi_hesap_id, karsi_banka_kodu, kendi_hesabina, otomatik_talimat
FROM islemler
WHERE islem_turu_kodu IN ('FATURA', 'FAST') AND islem_id % 9973 = 17;

SELECT setval(pg_get_serial_sequence('islemler', 'islem_id'), (SELECT max(islem_id) FROM islemler));


UPDATE islemler i SET islem_zamani = h.acilis_tarihi - INTERVAL '3 days' + INTERVAL '10 hours'
FROM hesaplar h
WHERE h.hesap_id = i.hesap_id
  AND i.islem_id IN (SELECT j.islem_id
                     FROM islemler j JOIN hesaplar g ON g.hesap_id = j.hesap_id
                     WHERE j.islem_turu_kodu = 'FATURA' AND g.hesap_turu = 'vadesiz' AND g.para_birimi = 'TRY'
                     ORDER BY md5('ao' || j.islem_id) LIMIT 6);

INSERT INTO islemler (hesap_id, islem_zamani, islem_turu_kodu, yon, tutar, kanal)
SELECT h.hesap_id, uretim.zt(h.kapanis_tarihi + 5, 12, 0), 'FATURA', 'cikis', 420.50, 'sistem'
FROM hesaplar h
WHERE h.durum = 'kapali' AND h.hesap_turu = 'vadesiz' AND h.para_birimi = 'TRY'
  AND h.kapanis_tarihi < DATE '2026-09-20' AND h.hesap_id % 7 = 3;

UPDATE islemler SET yon = 'cikis'
WHERE islem_id IN (SELECT islem_id FROM islemler WHERE islem_turu_kodu = 'MAAS'
                   ORDER BY md5('yc' || islem_id) LIMIT 4);

UPDATE kart_harcamalari h SET kampanya_id = k.kampanya_id, indirim_tutari = round(h.tutar * k.indirim_orani / 100, 2)
FROM kampanyalar k
WHERE h.kategori_kodu = k.kategori_kodu AND h.harcama_zamani::date = k.bitis + 1
  AND h.kampanya_id IS NULL AND h.harcama_id % 7 = 0;

UPDATE kart_harcamalari h SET kampanya_id = kh.kampanya_id, indirim_tutari = round(h.tutar * k.indirim_orani / 100, 2)
FROM kartlar c, kampanya_hedefleri kh, kampanyalar k
WHERE c.kart_id = h.kart_id AND kh.musteri_id = c.musteri_id AND kh.grup = 'kontrol'
  AND k.kampanya_id = kh.kampanya_id AND h.kategori_kodu = k.kategori_kodu
  AND h.harcama_zamani::date BETWEEN k.baslangic AND k.bitis
  AND h.harcama_id % 31 = 0 AND kh.kampanya_id = 1;

-- ---------------------------------------------------------------------
-- 18. Sıra numaralarını ayarla ve geçici alanı sil
-- ---------------------------------------------------------------------
SELECT setval(pg_get_serial_sequence('musteriler', 'musteri_id'), (SELECT max(musteri_id) FROM musteriler));
SELECT setval(pg_get_serial_sequence('hesaplar', 'hesap_id'), (SELECT max(hesap_id) FROM hesaplar));

DROP SCHEMA uretim CASCADE;

COMMIT;


SELECT count(*) FROM musteriler;
