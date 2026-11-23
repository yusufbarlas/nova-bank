-- G2 Ana banka skoru
-- Müşterilerin ne kadarı bizi ana banka olarak kullanıyor, hangi işarette takılıyor?
-- Bir satır (karne): bir açık müşteri; 5 işaret (0/1), skor (0-5), grup (P5).
-- Dönem: 2026-07-03 - 2026-09-30 (rapor tarihinden önceki 90 gün, P3).
-- 90 günü dolmamış müşteriler (kayıt 2026-07-03'ten sonra) skora girmez.
-- Aylık eşikler 90 günün ortalaması: kart >= 15 harcama, uygulama >= 24 gün.

with kapsam as (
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
ozet_gruplar as (
    -- her grupta kaç müşteri, toplamın yüzde kaçı
    select
        grup,
        count(*) as musteri_sayisi,
        round(count(*) * 100.0 / sum(count(*)) over (), 2) as pay_yuzde
    from karne
    group by grup
),
ozet_isaretler as (
    -- her işareti taşımayan müşteri sayısı
    select
        count(*) filter (where maas_isareti = 0)     as maas_eksik,
        count(*) filter (where sizinti_isareti = 0)  as sizinti_eksik,
        count(*) filter (where talimat_isareti = 0)  as talimat_eksik,
        count(*) filter (where kart_isareti = 0)     as kart_eksik,
        count(*) filter (where uygulama_isareti = 0) as uygulama_eksik
    from karne
)
-- özet 1 için: select * from ozet_gruplar order by musteri_sayisi desc;
select *
from ozet_isaretler;

-- Kontrol: kapsam 1594 müşteri; karne 1594 satır (LEFT JOIN kayıp/çoğaltma yok).
-- ozet_gruplar: pasif 617, ikincil 593, ana 384 (toplam 1594, paylar 100).
-- ozet_isaretler: maaş 973, sızıntı 1134, talimat 1238, kart 521, uygulama 700.

-- ---------------------------------------------------------------------
-- Doğrulama sorguları (anlamlandırmadaki sayılar)
-- Her biri yukarıdaki son select'in yerine yazılıp çalıştırılır.
-- ---------------------------------------------------------------------

-- 1. Grup x işaret taşıma oranı (H-1: ana %100 maaşlı)
-- select grup, count(*) as musteri_sayisi,
--        round(avg(maas_isareti) * 100, 1)     as maas_yuzde,
--        round(avg(sizinti_isareti) * 100, 1)  as sizinti_yuzde,
--        round(avg(talimat_isareti) * 100, 1)  as talimat_yuzde,
--        round(avg(kart_isareti) * 100, 1)     as kart_yuzde,
--        round(avg(uygulama_isareti) * 100, 1) as uygulama_yuzde
-- from karne group by grup order by grup;
-- Sonuç: ana 100/90,9/54,7/94,5/99,7 · ikincil 37,8/18,7/23,6/80,4/77,7 · pasif 2,1/0/1,0/37,8/8,1

-- 2. Ana gruba en yakınlar (H-2): maaşlı ve skoru 3 (bir işaret daha alırsa ana)
--    Her birinde 2 işaret eksik; hangi işaret kaç kişide eksik
-- select count(*) as musteri_sayisi,
--        count(*) filter (where sizinti_isareti = 0)  as sizinti_eksik,
--        count(*) filter (where talimat_isareti = 0)  as talimat_eksik,
--        count(*) filter (where kart_isareti = 0)     as kart_eksik,
--        count(*) filter (where uygulama_isareti = 0) as uygulama_eksik
-- from karne where skor = 3 and maas_isareti = 1;
-- Sonuç: 128 kişi; talimat 123, sızıntı 63, kart 37, uygulama 33

-- 3. Kayıt yılına ve yaşa göre (H-4, H-5); yaş rapor tarihine göre (E18)
-- select extract(year from m.kayit_tarihi) as kayit_yili, count(*) as musteri_sayisi,
--        round(100.0 * count(*) filter (where k.grup = 'ana') / count(*), 1)   as ana_yuzde,
--        round(100.0 * count(*) filter (where k.grup = 'pasif') / count(*), 1) as pasif_yuzde,
--        round(100.0 * avg(k.maas_isareti), 1)                                 as maasli_yuzde
-- from karne k inner join v_musteriler m on m.musteri_id = k.musteri_id
-- group by 1 order by 1;
-- Sonuç: 2024 ana 31,3 / maaşlı 47,7 · 2025 27,8 / 43,8 · 2026 17,3 / 30,2
-- Yaş için group by: extract(year from age(date '2026-09-30', m.dogum_tarihi)) P13 gruplarıyla
-- Sonuç: 51+ pasif 49,4 / maaşlı 25,7 · 36-50 ana 30,7

-- 4. Önceki dönem (H-3, mevsim): bütün tarihleri değiştirip çalıştır
--    2026-07-03 -> 2026-04-04, 2026-09-30 -> 2026-07-02; karşılaştırma iki dönemde de olan 1296 müşteriyle
-- Sonuç: ana %23,8 -> %26,5, pasif %39,9 -> %39,0; müşterilerin %86'sı aynı grupta
