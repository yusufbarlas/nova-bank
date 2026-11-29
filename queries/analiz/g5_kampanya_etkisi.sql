-- G5 Kampanya etkisi
-- 6 kart kampanyası gerçekten ek harcama yarattı mı, bitince harcama düştü mü, bankaya kâr getirdi mi?
-- Bir satır: kampanya. Hedef grubun değişiminden kontrol grubunun değişimi çıkarılır (farkların farkı).
-- Üç dönem: kampanyadan önceki 30 gün, kampanya, kampanyadan sonraki 30 gün (F'deki P7).
-- Dönem süreleri farklı olduğu için tutarlar kişi başı günlük; payda gruptaki herkes (harcaması 0 olanlar dahil).
-- Analize öncesi döneminin ilk günü açık kartı olan müşteriler girer (iki gruba aynı kural).
-- Banka ve kredi kartı birlikte. İndirim sadece hedef grubun, kampanya dönemi içindeki kampanyalı harcamaları.
-- Net kazanç = kampanya kategorisindeki ek komisyon - indirim (toplam harcama gürültülü, doğrulama 5).

with donemler as (
    -- her kampanyanın üç dönemi
    select
        kampanya_id,
        kategori_kodu,
        'oncesi'          as donem,
        baslangic - 30    as donem_baslangic,
        baslangic - 1     as donem_bitis,
        30                as gun_sayisi
    from v_kampanyalar
    union all
    select
        kampanya_id,
        kategori_kodu,
        'kampanya'                as donem,
        baslangic                 as donem_baslangic,
        bitis                     as donem_bitis,
        bitis - baslangic + 1     as gun_sayisi
    from v_kampanyalar
    union all
    select
        kampanya_id,
        kategori_kodu,
        'sonrasi'         as donem,
        bitis + 1         as donem_baslangic,
        bitis + 30        as donem_bitis,
        30                as gun_sayisi
    from v_kampanyalar
),
uygun_musteriler as (
    -- kampanya x müşteri; öncesi döneminin ilk günü açık kartı olanlar
    select
        kh.kampanya_id,
        kh.musteri_id,
        kh.grup
    from donemler d
    inner join v_kampanya_hedefleri kh
        on kh.kampanya_id = d.kampanya_id
    where d.donem = 'oncesi'
      and exists (
          select 1
          from v_kartlar k
          where k.musteri_id = kh.musteri_id
            and k.aktivasyon_tarihi <= d.donem_baslangic
            and (k.kapanis_tarihi is null or k.kapanis_tarihi > d.donem_baslangic)
      )
),
musteri_donem as materialized (
    -- kampanya x müşteri x dönem; harcaması olmayan müşteri 0 ile kalır
    select
        um.kampanya_id,
        um.musteri_id,
        um.grup,
        d.donem,
        d.gun_sayisi,
        sum(case when h.kategori_kodu = d.kategori_kodu then h.tutar else 0 end) as kategori_harcama,
        coalesce(sum(h.tutar), 0) as toplam_harcama,
        sum(case when h.kategori_kodu = d.kategori_kodu then h.uye_isyeri_komisyonu else 0 end) as kategori_komisyon,
        coalesce(sum(case
                         when h.kampanya_id = um.kampanya_id and h.kampanya_donemi_icinde
                         then h.indirim_tutari
                         else 0
                     end), 0) as indirim
    from uygun_musteriler um
    inner join donemler d
        on d.kampanya_id = um.kampanya_id
    left join v_kartlar k
        on k.musteri_id = um.musteri_id
    left join v_kart_harcamalari h
        on h.kart_id = k.kart_id
       and (h.harcama_zamani at time zone 'Europe/Istanbul')::date between d.donem_baslangic and d.donem_bitis
    group by um.kampanya_id, um.musteri_id, um.grup, d.donem, d.gun_sayisi
),
grup_donem as (
    -- kampanya x grup x dönem; kişi başı günlük tutarlar
    select
        kampanya_id,
        grup,
        donem,
        gun_sayisi,
        count(*) as kisi_sayisi,
        sum(kategori_harcama) / count(*) / gun_sayisi as gunluk_kategori,
        sum(toplam_harcama) / count(*) / gun_sayisi as gunluk_toplam,
        sum(kategori_komisyon) / count(*) / gun_sayisi as gunluk_kat_komisyon,
        sum(indirim) as toplam_indirim
    from musteri_donem
    group by kampanya_id, grup, donem, gun_sayisi
),
kampanya_ozet as (
    -- her kampanyanın 6 satırı (2 grup x 3 dönem) tek satırda yan yana
    select
        kampanya_id,
        max(case when donem = 'kampanya' then gun_sayisi end)                               as kampanya_gun,
        max(case when grup = 'hedef'   and donem = 'kampanya' then kisi_sayisi end)         as hedef_kisi,
        max(case when grup = 'kontrol' and donem = 'kampanya' then kisi_sayisi end)         as kontrol_kisi,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_kategori end)     as h_once_kat,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_kategori end)     as h_kamp_kat,
        max(case when grup = 'hedef'   and donem = 'sonrasi'  then gunluk_kategori end)     as h_sonra_kat,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_kategori end)     as k_once_kat,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_kategori end)     as k_kamp_kat,
        max(case when grup = 'kontrol' and donem = 'sonrasi'  then gunluk_kategori end)     as k_sonra_kat,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_toplam end)       as h_once_top,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_toplam end)       as h_kamp_top,
        max(case when grup = 'hedef'   and donem = 'sonrasi'  then gunluk_toplam end)       as h_sonra_top,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_toplam end)       as k_once_top,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_toplam end)       as k_kamp_top,
        max(case when grup = 'kontrol' and donem = 'sonrasi'  then gunluk_toplam end)       as k_sonra_top,
        max(case when grup = 'hedef'   and donem = 'oncesi'   then gunluk_kat_komisyon end) as h_once_katkom,
        max(case when grup = 'hedef'   and donem = 'kampanya' then gunluk_kat_komisyon end) as h_kamp_katkom,
        max(case when grup = 'kontrol' and donem = 'oncesi'   then gunluk_kat_komisyon end) as k_once_katkom,
        max(case when grup = 'kontrol' and donem = 'kampanya' then gunluk_kat_komisyon end) as k_kamp_katkom,
        max(case when grup = 'hedef'   and donem = 'kampanya' then toplam_indirim end)      as indirim
    from grup_donem
    group by kampanya_id
)
select
    kampanya_id,
    kampanya_gun,
    hedef_kisi,
    kontrol_kisi,
    -- TL / kişi / gün; karar kategori sütunlarına dayanır
    round((h_kamp_kat - h_once_kat) - (k_kamp_kat - k_once_kat), 2) as net_etki_kategori,
    round((h_sonra_kat - h_once_kat) - (k_sonra_kat - k_once_kat), 2) as one_cekme_kategori,
    -- toplam ve kaydırma: plasebo testinde kampanya yokken de aynı büyüklükte oynuyor (doğrulama 5), sadece bilgi için
    round((h_kamp_top - h_once_top) - (k_kamp_top - k_once_top), 2) as net_etki_toplam,
    round(((h_kamp_kat - h_once_kat) - (k_kamp_kat - k_once_kat))
        - ((h_kamp_top - h_once_top) - (k_kamp_top - k_once_top)), 2) as kaydirma,
    -- TL; kampanya kategorisindeki etki üzerinden
    round(((h_kamp_kat - h_once_kat) - (k_kamp_kat - k_once_kat)) * kampanya_gun * hedef_kisi, 2) as ek_harcama,
    round(((h_kamp_katkom - h_once_katkom) - (k_kamp_katkom - k_once_katkom)) * kampanya_gun * hedef_kisi, 2) as ek_komisyon,
    indirim,
    round(((h_kamp_katkom - h_once_katkom) - (k_kamp_katkom - k_once_katkom)) * kampanya_gun * hedef_kisi
        - indirim, 2) as net_kazanc
from kampanya_ozet
order by kampanya_id;

-- Kontrol:
-- donemler 18 satır (6 kampanya x 3 dönem).
-- uygun_musteriler 1421 satır; v_kampanya_hedefleri 1434, kuralla 13 kişi düştü (hedef 10, kontrol 3).
-- musteri_donem 4263 satır (1421 x 3); harcaması olmayan 1 satır.
-- grup_donem 36 satır; bir grubun kişi sayısı üç dönemde aynı; kontrol grubunun indirimi 0.
-- Sonuç 6 satır. Kampanya 1'in kontrol grubu 18 kişi (küçük örneklem).

-- ---------------------------------------------------------------------
-- Doğrulama sorguları (anlamlandırmadaki sayılar)
-- Hepsi son select'in yerine yazılır.
-- ---------------------------------------------------------------------

-- 1. Kuraldan önce ve sonra kişi sayıları (uygunluk kontrolü)
-- select h.kampanya_id,
--        h.grup,
--        count(*) as listedeki,
--        count(u.musteri_id) as uygun,
--        count(*) - count(u.musteri_id) as dusen
-- from v_kampanya_hedefleri h
-- left join uygun_musteriler u
--     on u.kampanya_id = h.kampanya_id
--    and u.musteri_id = h.musteri_id
-- group by h.kampanya_id, h.grup
-- order by h.kampanya_id, h.grup;
-- Sonuç: toplam 1434 -> 1421; düşen K1 hedef 1, K2 kontrol 2, K4 hedef 2 / kontrol 1, K6 hedef 5 / kontrol 2.

-- 2. Altı kampanyanın toplamı (gözlem)
-- select round(sum(indirim), 2) as toplam_indirim,
--        round(sum(((h_kamp_katkom - h_once_katkom) - (k_kamp_katkom - k_once_katkom)) * kampanya_gun * hedef_kisi), 2) as toplam_ek_komisyon,
--        round(sum(((h_kamp_katkom - h_once_katkom) - (k_kamp_katkom - k_once_katkom)) * kampanya_gun * hedef_kisi - indirim), 2) as toplam_net_kazanc
-- from kampanya_ozet;
-- Sonuç: indirim 56.293,01 TL, ek komisyon 16.975,26 TL, net -39.317,75 TL.

-- 3. Başabaş indirim oranı (H2); kampanya kategorisindeki ek harcama ve ek komisyonla
-- Başabaş = ek komisyon / indirimli harcama x 100. İndirim oranı bunun altındaysa kampanya kâr eder.
-- select o.kampanya_id,
--        k.indirim_orani as indirim_yuzde,
--        round(i.indirimli_harcama, 0) as indirimli_harcama,
--        round(((o.h_kamp_kat - o.h_once_kat) - (o.k_kamp_kat - o.k_once_kat)) * o.kampanya_gun * o.hedef_kisi
--              / i.indirimli_harcama, 2) as ek_harcama_bolu_indirimli,
--        round(((o.h_kamp_katkom - o.h_once_katkom) - (o.k_kamp_katkom - o.k_once_katkom)) * o.kampanya_gun * o.hedef_kisi * 100.0
--              / i.indirimli_harcama, 2) as basabas_yuzde
-- from kampanya_ozet o
-- inner join v_kampanyalar k
--     on k.kampanya_id = o.kampanya_id
-- inner join (
--     select um.kampanya_id,
--            sum(h.tutar) as indirimli_harcama
--     from uygun_musteriler um
--     inner join v_kartlar kr
--         on kr.musteri_id = um.musteri_id
--     inner join v_kart_harcamalari h
--         on h.kart_id = kr.kart_id
--        and h.kampanya_id = um.kampanya_id
--        and h.kampanya_donemi_icinde
--     where um.grup = 'hedef'
--     group by um.kampanya_id
-- ) i
--     on i.kampanya_id = o.kampanya_id
-- order by o.kampanya_id;
-- Sonuç (indirim % / başabaş %): K1 0,50 / 0,30 · K2 1,00 / 0,72 · K3 2,00 / 0,33 · K4 5,00 / 1,00
-- · K5 1,00 / 0,54 · K6 3,00 / 0,99. Altı kampanyada da indirim oranı başabaşın üstünde.

-- 4. Öne çekme: kampanya dönemindeki ek kategori harcamasının ne kadarı sonraki 30 günde geri gitti (H3)
-- select kampanya_id,
--        round(((h_kamp_kat - h_once_kat) - (k_kamp_kat - k_once_kat)) * kampanya_gun, 0) as kampanyada_ek_kisi_basi,
--        round(((h_sonra_kat - h_once_kat) - (k_sonra_kat - k_once_kat)) * 30, 0) as sonrasinda_kisi_basi,
--        round(-100.0 * ((h_sonra_kat - h_once_kat) - (k_sonra_kat - k_once_kat)) * 30
--              / (((h_kamp_kat - h_once_kat) - (k_kamp_kat - k_once_kat)) * kampanya_gun), 0) as geri_giden_yuzde
-- from kampanya_ozet
-- order by kampanya_id;
-- Sonuç: K2 %53 ve K4 %54 geri gitti (öne çekme); K1 %8, K5 %18; K3 ve K6'da sonrasında da yüksek kaldı.

-- 5. Plasebo testi: kampanya yokken aynı ölçüm ne veriyor? (toplam ve kaydırma gürültü mü)
-- donemler'deki altı tarih ifadesini 120 gün geri kaydır:
--   baslangic - 150 / baslangic - 121 · baslangic - 120 / bitis - 120 · bitis - 119 / bitis - 90
-- ve ana select'i çalıştır. Kampanya 1 veri başlangıcından önceye düştüğü için çıkmaz.
-- Sonuç: kampanya yokken net_etki_toplam -82,72 ... +39,74, kaydirma -52,10 ... +89,80; gerçek sonuçla aynı büyüklük,
-- yani bu iki sütun gürültü. net_etki_kategori -12,35 ... +7,07; elektronikte -64,72 (nadir ve pahalı kategori oynak).
