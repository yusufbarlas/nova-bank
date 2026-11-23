-- G1 Maaş sızıntısı
-- Maaşını bize yatıran müşterilerin ne kadarı maaşını birkaç gün içinde başka bankadaki
-- kendi hesabına gönderiyor, artıyor mu, bize kaç TL fonlama avantajı kaybettiriyor?
-- Bir satır (musteri_ay): müşteri x ay (maaşın yattığı ay). Ayda en fazla 1 maaş var.
-- Sızıntı: maaş günü ile +3 gün arasında kendi başka banka hesabına giden para (P1).
-- Sızdıran = oran >= %50 (P4 ile aynı eşik). FTP kaybı = giden x aylık referans faiz / 12,
-- paranın 1 ay hesapta kalacağı varsayımıyla tahmini üst sınır (E20).
-- İki sorgu var: Sorgu 1 trend (ay ay), Sorgu 2 fotoğraf (son 90 gün, G2 ile aynı taban).
-- Not: maas_girisleri ve kendi_cikislar "materialized"; yoksa PostgreSQL CTE'yi sorgunun içine
-- katıp her maaş için v_islemler'i yeniden tarıyor, sorgu dakikalarca sürüyor.

-- ---------------------------------------------------------------------
-- Sorgu 1: trend (bir satır = ay). Dönem 2025-01 - 2026-09, kapanmış müşterilerin geçmişi dahil (E19).
-- ---------------------------------------------------------------------

with maas_girisleri as materialized (
    -- her maaş tek satır; ilk 3 ay (2024-10 - 2024-12) ince olduğu için hariç
    select vh.musteri_id,
           vi.analiz_tarihi as maas_tarihi,
           vi.tutar as maas_tl
    from v_islemler vi
    inner join v_hesaplar vh
        on vi.hesap_id = vh.hesap_id
    where vi.islem_turu_kodu = 'MAAS'
      and vi.yon = 'giris'
      and vi.analiz_tarihi >= '2025-01-01'
),
kendi_cikislar as materialized (
    -- müşterinin başka bankadaki kendi hesabına giden her çıkış
    select vh.musteri_id,
           vi.analiz_tarihi as cikis_tarihi,
           vi.tutar as cikis_tl
    from v_islemler vi
    inner join v_hesaplar vh
        on vi.hesap_id = vh.hesap_id
    where vi.kendi_hesabina = true
      and vi.yon = 'cikis'
),
maas_sizinti as (
    -- her maaşa sonraki 3 günde giden toplam (P1); sızıntısız maaş 0 ile kalır
    select mg.musteri_id,
           mg.maas_tarihi,
           mg.maas_tl,
           coalesce(sum(kc.cikis_tl), 0) as giden_tl
    from maas_girisleri mg
    left join kendi_cikislar kc
        on kc.musteri_id = mg.musteri_id
       and kc.cikis_tarihi between mg.maas_tarihi and mg.maas_tarihi + 3
    group by mg.musteri_id, mg.maas_tarihi, mg.maas_tl
),
musteri_ay as (
    -- ay, oran, grup ve FTP kaybı (1 ay varsayımı, E20)
    select ms.musteri_id,
           vrf.ay,
           ms.maas_tarihi,
           ms.maas_tl,
           ms.giden_tl,
           ms.giden_tl / ms.maas_tl * 100 as sizinti_orani,
           case
               when ms.giden_tl / ms.maas_tl * 100 = 0 then 'yok'
               when ms.giden_tl / ms.maas_tl * 100 < 50 then '%1-49'
               else '%50+'
           end as sizinti_grubu,
           ms.giden_tl * vrf.yillik_oran / 100 / 12 as ftp_kaybi_tl
    from maas_sizinti ms
    inner join v_referans_faizler vrf
        on date_trunc('month', ms.maas_tarihi)::date = vrf.ay
)
,
ay_ozet as (
    -- ay ay toplam: kişi oranı ve tutar oranı
    select ay,
           count(maas_tl) as maasli_musteri,
           count(*) filter (where sizinti_grubu = '%50+') as sizdiran_musteri,
           count(*) filter (where sizinti_grubu = '%50+') * 100.0 / count(maas_tl) as kisi_orani,
           sum(maas_tl) as maas_toplam_tl,
           sum(giden_tl) as giden_toplam_tl,
           sum(giden_tl) * 100.0 / sum(maas_tl) as tutar_orani,
           sum(ftp_kaybi_tl) as ftp_kaybi_tl
    from musteri_ay
    group by ay
)
select ay,
       maasli_musteri,
       sizdiran_musteri,
       round(kisi_orani, 2) as kisi_orani,
       maas_toplam_tl,
       giden_toplam_tl,
       round(tutar_orani, 2) as tutar_orani,
       round(ftp_kaybi_tl, 2) as ftp_kaybi_tl
from ay_ozet
order by ay;

-- Kontrol: maas_girisleri 6708, kendi_cikislar 3710, maas_sizinti 6708, musteri_ay 6708 satır
-- (JOIN sonrası kayıp/çoğaltma yok); gruplar yok 4200, %1-49 795, %50+ 1713.
-- ay_ozet 21 satır; maasli_musteri toplamı 6708, sizdiran_musteri toplamı 1713.

-- ---------------------------------------------------------------------
-- Sorgu 2: fotoğraf (bir satır = sızıntı grubu x ana banka grubu)
-- Dönem 2026-07-03 - 2026-09-30, en az 2 maaş (P2), kapsam G2'nin karnesi (E19).
-- İlk 4 parça Sorgu 1 ile aynı; G2 zinciri g2_ana_banka_skoru.sql'den (kapsam - karne).
-- ---------------------------------------------------------------------

with maas_girisleri as materialized (
    -- her maaş tek satır; ilk 3 ay (2024-10 - 2024-12) ince olduğu için hariç
    select vh.musteri_id,
           vi.analiz_tarihi as maas_tarihi,
           vi.tutar as maas_tl
    from v_islemler vi
    inner join v_hesaplar vh
        on vi.hesap_id = vh.hesap_id
    where vi.islem_turu_kodu = 'MAAS'
      and vi.yon = 'giris'
      and vi.analiz_tarihi >= '2025-01-01'
),
kendi_cikislar as materialized (
    -- müşterinin başka bankadaki kendi hesabına giden her çıkış
    select vh.musteri_id,
           vi.analiz_tarihi as cikis_tarihi,
           vi.tutar as cikis_tl
    from v_islemler vi
    inner join v_hesaplar vh
        on vi.hesap_id = vh.hesap_id
    where vi.kendi_hesabina = true
      and vi.yon = 'cikis'
),
maas_sizinti as (
    -- her maaşa sonraki 3 günde giden toplam (P1); sızıntısız maaş 0 ile kalır
    select mg.musteri_id,
           mg.maas_tarihi,
           mg.maas_tl,
           coalesce(sum(kc.cikis_tl), 0) as giden_tl
    from maas_girisleri mg
    left join kendi_cikislar kc
        on kc.musteri_id = mg.musteri_id
       and kc.cikis_tarihi between mg.maas_tarihi and mg.maas_tarihi + 3
    group by mg.musteri_id, mg.maas_tarihi, mg.maas_tl
),
musteri_ay as (
    -- ay, oran, grup ve FTP kaybı (1 ay varsayımı, E20)
    select ms.musteri_id,
           vrf.ay,
           ms.maas_tarihi,
           ms.maas_tl,
           ms.giden_tl,
           ms.giden_tl / ms.maas_tl * 100 as sizinti_orani,
           case
               when ms.giden_tl / ms.maas_tl * 100 = 0 then 'yok'
               when ms.giden_tl / ms.maas_tl * 100 < 50 then '%1-49'
               else '%50+'
           end as sizinti_grubu,
           ms.giden_tl * vrf.yillik_oran / 100 / 12 as ftp_kaybi_tl
    from maas_sizinti ms
    inner join v_referans_faizler vrf
        on date_trunc('month', ms.maas_tarihi)::date = vrf.ay
)
,
kapsam as (
    -- açık ve 90 günü dolmuş müşteriler
    select musteri_id
    from v_musteriler
    where durum = 'acik'
      and kayit_tarihi <= date '2026-07-03'
),
hesap_islemleri as (
    -- kapsamdaki müşterilerin dönemdeki işlemleri
    select
        h.musteri_id,
        i.analiz_tarihi,
        i.islem_turu_kodu,
        i.yon,
        i.tutar,
        i.kendi_hesabina,
        i.otomatik_talimat
    from kapsam k
    inner join v_hesaplar h
        on h.musteri_id = k.musteri_id
    inner join v_islemler i
        on i.hesap_id = h.hesap_id
    where i.analiz_tarihi between '2026-07-03' and '2026-09-30'
),
maaslar as (
    -- her maaş tek satır
    select musteri_id, analiz_tarihi as maas_tarihi, tutar
    from hesap_islemleri
    where islem_turu_kodu = 'MAAS'
      and yon = 'giris'
),
maas as (
    -- maaş sayısı ve toplamı
    select
        musteri_id,
        count(*) as maas_sayisi,
        sum(tutar) as maas_toplam_tl
    from maaslar
    group by musteri_id
),
sizinti as (
    -- maaştan sonraki 3 gün içinde kendi başka banka hesabına giden (P1)
    select
        ms.musteri_id,
        sum(t.tutar) as sizinti_tl
    from maaslar ms
    inner join hesap_islemleri t
        on t.musteri_id = ms.musteri_id
       and t.analiz_tarihi between ms.maas_tarihi and ms.maas_tarihi + 3
    where t.yon = 'cikis'
      and t.kendi_hesabina = true
    group by ms.musteri_id
),
talimat as (
    -- talimatlı ödeme sayısı
    select musteri_id, count(*) as talimat_sayisi
    from hesap_islemleri
    where otomatik_talimat = true
    group by musteri_id
),
kart as (
    -- kart harcaması sayısı (banka + kredi kartı)
    select kr.musteri_id, count(*) as kart_harcama_sayisi
    from kapsam k
    inner join v_kartlar kr
        on kr.musteri_id = k.musteri_id
    inner join v_kart_harcamalari kh
        on kh.kart_id = kr.kart_id
    where kh.harcama_zamani::date between '2026-07-03' and '2026-09-30'
    group by kr.musteri_id
),
uygulama as (
    -- giriş günü sayısı (günde bir satır)
    select da.musteri_id, count(*) as giris_gunu
    from kapsam k
    inner join v_dijital_aktivite da
        on da.musteri_id = k.musteri_id
    where da.tarih between '2026-07-03' and '2026-09-30'
    group by da.musteri_id
),
isaretler as (
    -- her müşteri için 5 işaret (P4)
    select
        k.musteri_id,
        case when m.maas_sayisi >= 2 then 1 else 0 end as maas_isareti,
        case when m.maas_sayisi >= 2
              and coalesce(s.sizinti_tl, 0) / m.maas_toplam_tl < 0.50
             then 1 else 0 end as sizinti_isareti,
        case when t.talimat_sayisi >= 1 then 1 else 0 end as talimat_isareti,
        case when ka.kart_harcama_sayisi >= 15 then 1 else 0 end as kart_isareti,
        case when u.giris_gunu >= 24 then 1 else 0 end as uygulama_isareti
    from kapsam k
    left join maas m      on m.musteri_id = k.musteri_id
    left join sizinti s   on s.musteri_id = k.musteri_id
    left join talimat t   on t.musteri_id = k.musteri_id
    left join kart ka     on ka.musteri_id = k.musteri_id
    left join uygulama u  on u.musteri_id = k.musteri_id
),
karne as (
    -- skor = 5 işaretin toplamı; grup P5'e göre
    select
        *,
        maas_isareti + sizinti_isareti + talimat_isareti + kart_isareti + uygulama_isareti as skor,
        case maas_isareti + sizinti_isareti + talimat_isareti + kart_isareti + uygulama_isareti
            when 5 then 'ana'
            when 4 then 'ana'
            when 3 then 'ikincil'
            when 2 then 'ikincil'
            else 'pasif'
        end as grup
    from isaretler
),
donem_ozet as (
    -- son 90 günde en az 2 maaşı olan müşteriler (P2); oran 90 günün toplamından
    select
        ma.musteri_id,
        k.grup as ana_banka_grubu,
        count(*) as maas_sayisi,
        sum(ma.maas_tl) as maas_toplam_tl,
        sum(ma.giden_tl) as giden_toplam_tl,
        sum(ma.giden_tl) * 100.0 / sum(ma.maas_tl) as sizinti_orani,
        case
            when sum(ma.giden_tl) = 0 then 'yok'
            when sum(ma.giden_tl) * 100.0 / sum(ma.maas_tl) < 50 then '%1-49'
            else '%50+'
        end as sizinti_grubu,
        sum(ma.ftp_kaybi_tl) as ftp_kaybi_tl
    from musteri_ay ma
    inner join karne k
        on k.musteri_id = ma.musteri_id
    where ma.maas_tarihi between '2026-07-03' and '2026-09-30'
    group by ma.musteri_id, k.grup
    having count(*) >= 2
)
select
    sizinti_grubu,
    ana_banka_grubu,
    count(*) as musteri_sayisi,
    round(count(*) * 100.0 / sum(count(*)) over (), 2) as musteri_payi,
    round(sum(maas_toplam_tl), 2) as maas_toplam_tl,
    round(sum(giden_toplam_tl), 2) as giden_toplam_tl,
    round(sum(giden_toplam_tl) * 100.0 / sum(maas_toplam_tl), 2) as tutar_orani,
    round(sum(ftp_kaybi_tl), 2) as ftp_kaybi_tl,
    round(sum(ftp_kaybi_tl) * 100.0 / sum(sum(ftp_kaybi_tl)) over (), 2) as ftp_payi
from donem_ozet
group by sizinti_grubu, ana_banka_grubu
order by sizinti_grubu, ana_banka_grubu;

-- Kontrol: donem_ozet 621 satır (G2'deki maaş müşterisi), %50+ 161 (G2 H-6 ile aynı).
-- Sonuç 7 satır; müşteri payları ve FTP payları toplamı ~100.

-- ---------------------------------------------------------------------
-- Doğrulama sorguları (anlamlandırmadaki sayılar)
-- 1-3 Sorgu 1'in son select'inin yerine, 4 Sorgu 2'nin son select'inin yerine yazılır.
-- ---------------------------------------------------------------------

-- 1. Geçen yılın aynı dönemi (karşılaştırma, H3, H5)
-- select
--     case
--         when ay between '2025-01-01' and '2025-09-01' then '2025 ocak-eylul'
--         when ay between '2026-01-01' and '2026-09-01' then '2026 ocak-eylul'
--     end as donem,
--     count(*) as ay_sayisi,
--     sum(maasli_musteri) as maasli_musteri_ay,
--     sum(sizdiran_musteri) as sizdiran_musteri_ay,
--     round(sum(sizdiran_musteri) * 100.0 / sum(maasli_musteri), 2) as kisi_orani,
--     round(sum(giden_toplam_tl) * 100.0 / sum(maas_toplam_tl), 2) as tutar_orani,
--     round(avg(tutar_orani), 2) as tutar_orani_aylik_ortalama,
--     round(sum(giden_toplam_tl) / sum(maasli_musteri)) as kisi_basi_giden_tl,
--     round(sum(maas_toplam_tl) / sum(maasli_musteri)) as kisi_basi_maas_tl,
--     round(sum(giden_toplam_tl), 2) as giden_toplam_tl,
--     round(sum(ftp_kaybi_tl), 2) as ftp_kaybi_tl,
--     round(sum(ftp_kaybi_tl) * 1200 / sum(giden_toplam_tl), 2) as ortalama_referans_faiz
-- from ay_ozet
-- where ay between '2025-01-01' and '2025-09-01'
--    or ay between '2026-01-01' and '2026-09-01'
-- group by 1
-- order by 1;
-- Sonuç: kişi oranı 24,23 -> 26,05; tutar oranı 21,38 -> 25,12 (aylık ortalama 22,12 -> 25,20);
-- kişi başı giden 12.820 -> 17.884 TL, kişi başı maaş 59.954 -> 71.200 TL;
-- giden 13,8 -> 85,1 milyon TL (6,2 kat), FTP kaybı 529 bin -> 2,78 milyon TL (5,2 kat);
-- ortalama referans faiz %46,2 -> %39,2.

-- 2. Kayıt çeyreğine göre kişi oranı (H2: müşteri karışımı)
-- select
--     to_char(m.kayit_tarihi, 'YYYY-"C"Q') as kayit_ceyregi,
--     count(*) filter (where ma.ay between '2025-01-01' and '2025-09-01') as maasli_2025,
--     round(count(*) filter (where ma.ay between '2025-01-01' and '2025-09-01' and ma.sizinti_grubu = '%50+') * 100.0
--           / nullif(count(*) filter (where ma.ay between '2025-01-01' and '2025-09-01'), 0), 1) as kisi_orani_2025,
--     count(*) filter (where ma.ay between '2026-01-01' and '2026-09-01') as maasli_2026,
--     round(count(*) filter (where ma.ay between '2026-01-01' and '2026-09-01' and ma.sizinti_grubu = '%50+') * 100.0
--           / nullif(count(*) filter (where ma.ay between '2026-01-01' and '2026-09-01'), 0), 1) as kisi_orani_2026
-- from musteri_ay ma
-- inner join v_musteriler m
--     on m.musteri_id = ma.musteri_id
-- group by 1
-- order by 1;
-- Sonuç: 2024-C4 33,8 -> 33,5 (değişmiyor); 2025-C1 14,6 -> 20,1; 2025-C2 19,3 -> 17,8;
-- 2026 döneminde 2025-C3 29,3, 2025-C4 29,9, 2026-C1 24,3.

-- 3. Kıdeme göre (müşterinin bizde kaçıncı ayı); ek bulgu
-- select
--     case
--         when x.kidem_ay < 3 then '0-2'
--         when x.kidem_ay < 6 then '3-5'
--         when x.kidem_ay < 12 then '6-11'
--         when x.kidem_ay < 18 then '12-17'
--         else '18+'
--     end as kidem_ay_grubu,
--     count(*) as maasli_musteri_ay,
--     round(count(*) filter (where x.sizinti_grubu = '%50+') * 100.0 / count(*), 2) as kisi_orani,
--     round(sum(x.giden_tl) * 100.0 / sum(x.maas_tl), 2) as tutar_orani
-- from (
--     select ma.*,
--            extract(year from age(ma.maas_tarihi, m.kayit_tarihi)) * 12
--          + extract(month from age(ma.maas_tarihi, m.kayit_tarihi)) as kidem_ay
--     from musteri_ay ma
--     inner join v_musteriler m
--         on m.musteri_id = ma.musteri_id
-- ) x
-- group by 1
-- order by min(x.kidem_ay);
-- Sonuç: kişi oranı 0-2 ay 25,44 · 3-5 25,97 · 6-11 25,64 · 12-17 24,02 · 18+ 28,83 (kıdem etkisi yok).

-- 4. Sızıntı kalıcı mı (H4): %50+ müşterilerin kaçı 90 gündeki her maaşında %50+
-- select
--     count(*) as sizdiran_musteri,
--     count(*) filter (where x.ay_50 = x.maas_sayisi) as her_maasinda_50_ustu
-- from (
--     select d.musteri_id,
--            d.maas_sayisi,
--            count(*) filter (where ma.sizinti_grubu = '%50+') as ay_50
--     from donem_ozet d
--     inner join musteri_ay ma
--         on ma.musteri_id = d.musteri_id
--        and ma.maas_tarihi between '2026-07-03' and '2026-09-30'
--     where d.sizinti_grubu = '%50+'
--     group by d.musteri_id, d.maas_sayisi
-- ) x;
-- Sonuç: 161 müşterinin 142'si (%88).
-- H1 ve öneri sayıları Sorgu 2'nin sonucundan: pasif + %50+ 13 kişi, FTP payı %5,58;
-- ikincil + %50+ 113 kişi, FTP payı %55,35; %50+ toplam 161 kişi, 882.989 TL (%79,4).
