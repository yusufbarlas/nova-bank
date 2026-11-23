-- G4 Harcama haritası
-- Müşteriler kartla neye harcıyor, yaş grubuna göre ve ay ay?
-- Bir satır: ay x yaş grubu x kategori. Pay = o ay o yaş grubunun kart harcaması içindeki yüzde.
-- Yaş harcamanın yapıldığı güne göre (yaş grupları F'deki P13).
-- Banka ve kredi kartı birlikte; kapanmış müşterilerin eski harcamaları da dahil.

with harcama as (
    -- her harcama tek satır
    select
        kh.tutar,
        kh.kategori_kodu,
        date_trunc('month', kh.harcama_zamani)::date as ay,
        case
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 18 and 25 then '18-25'
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 26 and 35 then '26-35'
            when extract(year from age(kh.harcama_zamani::date, m.dogum_tarihi)) between 36 and 50 then '36-50'
            else '51+'
        end as yas_grubu
    from v_kart_harcamalari kh
    inner join v_kartlar k
        on k.kart_id = kh.kart_id
    inner join v_musteriler m
        on m.musteri_id = k.musteri_id
),
ozet as (
    -- ay x yaş grubu x kategori toplamı
    select
        ay,
        yas_grubu,
        kategori_kodu,
        sum(tutar) as toplam_tutar
    from harcama
    group by ay, yas_grubu, kategori_kodu
)
select
    ay,
    yas_grubu,
    kategori_kodu,
    toplam_tutar,
    sum(toplam_tutar) over (partition by ay, yas_grubu) as grup_toplami,
    round(
        toplam_tutar * 100.0
        / nullif(sum(toplam_tutar) over (partition by ay, yas_grubu), 0),
        2
    ) as pay_yuzde
from ozet
order by ay, yas_grubu, pay_yuzde desc;

-- Kontrol: harcama 139624 satır, sonuç 840 satır
-- (24 ay x 4 grup x 9 kategori = 864; 24 kombinasyonda hiç harcama yok).
-- Her ay x yaş grubunun payları toplamı ~100.

-- ---------------------------------------------------------------------
-- Doğrulama sorguları (anlamlandırmadaki sayılar)
-- Hepsi son select'in yerine yazılır. Ortalamalar aylık payların ortalaması;
-- ilk üç ay (2024-10 - 2024-12) ince olduğu için 2025-01'den.
-- ---------------------------------------------------------------------

-- 1. Akaryakıt payı yaş grubuna göre (gözlem 1, karşılaştırma 3)
-- select yas_grubu,
--        round(avg(pay_yuzde) filter (where ay >= '2025-01-01'), 2) as ortalama_pay,
--        round(avg(pay_yuzde) filter (where ay between '2025-01-01' and '2025-12-01'), 2) as ortalama_pay_2025,
--        round(avg(pay_yuzde) filter (where ay between '2026-01-01' and '2026-09-01'), 2) as ortalama_pay_2026
-- from (
--     select ay,
--            yas_grubu,
--            kategori_kodu,
--            toplam_tutar * 100.0 / sum(toplam_tutar) over (partition by ay, yas_grubu) as pay_yuzde
--     from ozet
-- ) p
-- where kategori_kodu = 'AKARYAKIT'
-- group by yas_grubu
-- order by ortalama_pay desc;
-- Sonuç: 36-50 %26,00 · 51+ %22,84 · 26-35 %18,03 · 18-25 %7,82;
-- sıralama 2025'te (25,87 / 22,71 / 18,55 / 7,79) ve 2026'da (26,19 / 23,01 / 17,34 / 7,87) aynı.

-- 2. Seyahat payı dönemlere göre (gözlem 2, karşılaştırma 1 ve 2; H-1)
-- select yas_grubu,
--        case
--            when ay between '2026-01-01' and '2026-05-01' then '1 2026 ocak-mayis'
--            when ay between '2026-06-01' and '2026-08-01' then '2 2026 haziran-agustos'
--        end as donem,
--        round(avg(pay_yuzde), 2) as ortalama_pay,
--        round(avg(toplam_tutar)) as aylik_ortalama_tl
-- from (
--     select ay,
--            yas_grubu,
--            kategori_kodu,
--            toplam_tutar,
--            toplam_tutar * 100.0 / sum(toplam_tutar) over (partition by ay, yas_grubu) as pay_yuzde
--     from ozet
-- ) p
-- where kategori_kodu = 'SEYAHAT'
--   and ay between '2026-01-01' and '2026-08-01'
-- group by yas_grubu, 2
-- order by yas_grubu, 2;
-- Sonuç: 18-25 %3,03 -> %10,68 (aylık ~77 bin -> ~411 bin TL; haziran 11,69, temmuz 10,21, ağustos 10,13);
-- 26-35 %7,91 -> %20,81; 36-50 %5,78 -> %15,83; 51+ %4,63 -> %12,30.
-- Geçen yılla aynı aylar (haziran-eylül): where'de ay aralığını 2025-06 - 2025-09 ve 2026-06 - 2026-09 yap,
-- donem'i yıla göre kur. Sonuç: 18-25 %9,65 (2025) -> %10,02 (2026).

-- 3. 18-25'in akaryakıt payı yaz ve diğer aylar (gözlem 3)
-- select case when extract(month from ay) in (6, 7, 8) then 'yaz' else 'diger' end as mevsim,
--        round(avg(pay_yuzde), 2) as ortalama_pay
-- from (
--     select ay,
--            yas_grubu,
--            kategori_kodu,
--            toplam_tutar * 100.0 / sum(toplam_tutar) over (partition by ay, yas_grubu) as pay_yuzde
--     from ozet
-- ) p
-- where kategori_kodu = 'AKARYAKIT'
--   and yas_grubu = '18-25'
--   and ay >= '2025-01-01'
-- group by 1;
-- Sonuç: yaz %8,29, diğer %7,64.

-- 4. Bankanın toplam kart harcaması ay ay (gözlem 4)
-- select ay,
--        sum(toplam_tutar) as toplam_tl
-- from ozet
-- group by ay
-- order by ay;
-- Sonuç: 2024-11 340.199 TL -> 2026-09 16.157.514 TL (2024-10 7 Ekim'de başladığı için 53.500 TL).
