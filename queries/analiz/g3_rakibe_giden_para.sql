-- G3 Rakibe giden para
-- Müşterilerimiz bizim hesaptan başka bankalara düzenli ödeme yaparak orada kredi kartı
-- ya da kredi kullanıyor mu? Kaç kişi, ayda ne kadar, hangi bankalar, önce kime gidelim?
-- Bir satır (son select): müşteri x ürün türü x rakip banka, yani tek bir rakip ürün.
-- Dönem 2026-04-01 - 2026-09-30 (P6), sadece açık müşteriler, bütün hesapları (E22).
-- Düzenli = dönemde o ürüne >= 3 ödeme (P6, ürün başına); geçmeyenler "duzensiz" (E23).
-- Ortalama aylık ödeme = toplam / ödeme yapılan ay sayısı (E23).
-- Durum: son 2 ayda (ağustos ya da eylül) ödeme varsa "devam ediyor" (E23, 23 Kasım).
-- İki sorgu var: Sorgu 1 rakip ürün listesi, Sorgu 2 G2 grubuna göre kırılım.

-- ---------------------------------------------------------------------
-- Sorgu 1: rakip ürün listesi (bir satır = müşteri x ürün x banka)
-- ---------------------------------------------------------------------

with kapsam as (
    -- açık müşteriler (E22)
    select musteri_id
    from v_musteriler
    where durum = 'acik'
),
rakip_odemeler as materialized (
    -- dönemdeki başka bankaya kart borcu ve kredi taksiti ödemeleri
    select vh.musteri_id,
           vi.islem_turu_kodu as urun_turu,
           vi.karsi_banka_kodu as banka_kodu,
           vi.analiz_tarihi as odeme_tarihi,
           vi.tutar as odeme_tl
    from kapsam k
    inner join v_hesaplar vh
        on vh.musteri_id = k.musteri_id
    inner join v_islemler vi
        on vi.hesap_id = vh.hesap_id
    where vi.islem_turu_kodu in ('KART_BORCU_DIS', 'KREDI_TAKSIT_DIS')
      and vi.yon = 'cikis'
      and vi.analiz_tarihi between '2026-04-01' and '2026-09-30'
),
aylik_odemeler as (
    -- her ürünün ay ay ödemesi
    select musteri_id,
           urun_turu,
           banka_kodu,
           date_trunc('month', odeme_tarihi)::date as ay,
           sum(odeme_tl) as odeme_tl,
           count(*) as odeme_sayisi
    from rakip_odemeler
    group by musteri_id, urun_turu, banka_kodu, date_trunc('month', odeme_tarihi)
),
rakip_urunler as (
    -- 6 ay tek satıra iner: sayı, toplam, ortalama, son ay, durum, düzen
    select musteri_id,
           urun_turu,
           banka_kodu,
           sum(odeme_sayisi) as odeme_sayisi,
           count(*) as odeme_ay_sayisi,
           sum(odeme_tl) as toplam_odeme_tl,
           sum(odeme_tl) / count(*) as ortalama_aylik_tl,
           max(ay) as son_odeme_ayi,
           case
               when max(ay) >= '2026-08-01' then 'devam ediyor'
               else 'durmus'
           end as durum,
           case
               when sum(odeme_sayisi) >= 3 then 'duzenli'
               else 'duzensiz'
           end as odeme_duzeni
    from aylik_odemeler
    group by musteri_id, urun_turu, banka_kodu
)
select ru.musteri_id,
       ru.urun_turu,
       ru.banka_kodu,
       vb.banka_adi,
       ru.odeme_sayisi,
       ru.odeme_ay_sayisi,
       round(ru.toplam_odeme_tl, 2) as toplam_odeme_tl,
       round(ru.ortalama_aylik_tl, 2) as ortalama_aylik_tl,
       ru.son_odeme_ayi,
       ru.durum,
       ru.odeme_duzeni
from rakip_urunler ru
inner join v_bankalar vb
    on vb.banka_kodu = ru.banka_kodu
order by ru.musteri_id, ru.urun_turu;

-- Kontrol: rakip_odemeler 2518, aylik_odemeler 2518 satır (her ürüne ayda en fazla 1 ödeme),
-- odeme_sayisi toplamı 2518; rakip_urunler 575 satır = farklı müşteri x ürün x banka sayısı;
-- 6 aydan fazla ay sayısı 0. Son select 575 satır (banka adı eklenince kayıp yok), 537 müşteri.

-- ---------------------------------------------------------------------
-- Sorgu 2: G2 grubuna göre (bir satır = G2 grubu)
-- İlk 5 parça Sorgu 1 ile aynı; G2 zinciri g2_ana_banka_skoru.sql'den (g2_kapsam - karne).
-- G2'nin kapsam'ı burada g2_kapsam adını alır (Sorgu 1'deki kapsam ile çakışmasın).
-- Sadece düzenli ve devam eden ürünler sayılır.
-- ---------------------------------------------------------------------

with kapsam as (
    -- açık müşteriler (E22)
    select musteri_id
    from v_musteriler
    where durum = 'acik'
),
rakip_odemeler as materialized (
    -- dönemdeki başka bankaya kart borcu ve kredi taksiti ödemeleri
    select vh.musteri_id,
           vi.islem_turu_kodu as urun_turu,
           vi.karsi_banka_kodu as banka_kodu,
           vi.analiz_tarihi as odeme_tarihi,
           vi.tutar as odeme_tl
    from kapsam k
    inner join v_hesaplar vh
        on vh.musteri_id = k.musteri_id
    inner join v_islemler vi
        on vi.hesap_id = vh.hesap_id
    where vi.islem_turu_kodu in ('KART_BORCU_DIS', 'KREDI_TAKSIT_DIS')
      and vi.yon = 'cikis'
      and vi.analiz_tarihi between '2026-04-01' and '2026-09-30'
),
aylik_odemeler as (
    -- her ürünün ay ay ödemesi
    select musteri_id,
           urun_turu,
           banka_kodu,
           date_trunc('month', odeme_tarihi)::date as ay,
           sum(odeme_tl) as odeme_tl,
           count(*) as odeme_sayisi
    from rakip_odemeler
    group by musteri_id, urun_turu, banka_kodu, date_trunc('month', odeme_tarihi)
),
rakip_urunler as (
    -- 6 ay tek satıra iner: sayı, toplam, ortalama, son ay, durum, düzen
    select musteri_id,
           urun_turu,
           banka_kodu,
           sum(odeme_sayisi) as odeme_sayisi,
           count(*) as odeme_ay_sayisi,
           sum(odeme_tl) as toplam_odeme_tl,
           sum(odeme_tl) / count(*) as ortalama_aylik_tl,
           max(ay) as son_odeme_ayi,
           case
               when max(ay) >= '2026-08-01' then 'devam ediyor'
               else 'durmus'
           end as durum,
           case
               when sum(odeme_sayisi) >= 3 then 'duzenli'
               else 'duzensiz'
           end as odeme_duzeni
    from aylik_odemeler
    group by musteri_id, urun_turu, banka_kodu
),
rakip_musteri as (
    -- düzenli ve devam eden ürünü olan müşteri; ürün türüne göre işaret ve aylık TL
    select musteri_id,
           bool_or(urun_turu = 'KART_BORCU_DIS') as rakip_kart,
           bool_or(urun_turu = 'KREDI_TAKSIT_DIS') as rakip_kredi,
           sum(ortalama_aylik_tl) as aylik_tl
    from rakip_urunler
    where odeme_duzeni = 'duzenli'
      and durum = 'devam ediyor'
    group by musteri_id
),
g2_kapsam as (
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
    from g2_kapsam k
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
    from g2_kapsam k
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
    from g2_kapsam k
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
    from g2_kapsam k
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
)
select coalesce(ka.grup, 'g2 disi') as ana_banka_grubu,
       count(*) as musteri_sayisi,
       count(rm.musteri_id) as rakip_urunlu,
       round(count(rm.musteri_id) * 100.0 / count(*), 2) as rakip_orani,
       count(*) filter (where rm.rakip_kart) as rakip_kartli,
       count(*) filter (where rm.rakip_kredi) as rakip_kredili,
       round(sum(rm.aylik_tl), 2) as aylik_tl,
       round(sum(rm.aylik_tl) * 100.0 / sum(sum(rm.aylik_tl)) over (), 2) as tl_payi
from kapsam k
left join karne ka
    on ka.musteri_id = k.musteri_id
left join rakip_musteri rm
    on rm.musteri_id = k.musteri_id
group by coalesce(ka.grup, 'g2 disi')
order by ana_banka_grubu;

-- Kontrol: karne 1594 satır (ana 384, ikincil 593, pasif 617; G2 ile aynı), g2 disi 294;
-- musteri_sayisi toplamı 1888 (açık müşteri), rakip_urunlu toplamı 424. Sonuç 4 satır.

-- ---------------------------------------------------------------------
-- Doğrulama sorguları (anlamlandırmadaki sayılar)
-- 1-6 Sorgu 1'in son select'inin yerine, 7-8 Sorgu 2'nin son select'inin yerine yazılır.
-- ---------------------------------------------------------------------

-- 1. Kaç kişi, aktif müşterilere oranı, ayda ne kadar (gözlem)
-- aktif müşteri (F, P3): rapor tarihinden önceki 90 günde kendi başlattığı işlem ya da kart harcaması
-- olan açık müşteri; maaş, faiz ve başkasından gelen havale / EFT / FAST sayılmaz
-- select
--     (select count(distinct musteri_id) from rakip_urunler
--      where odeme_duzeni = 'duzenli' and durum = 'devam ediyor') as rakip_urunlu_musteri,
--     (select count(*) from rakip_urunler
--      where odeme_duzeni = 'duzenli' and durum = 'devam ediyor') as rakip_urun,
--     (select count(*) from (
--          select musteri_id from rakip_urunler
--          where odeme_duzeni = 'duzenli' and durum = 'devam ediyor'
--          group by musteri_id having count(*) >= 2) x) as iki_urunlu_musteri,
--     (select count(*) from (
--          select vh.musteri_id
--          from kapsam k
--          inner join v_hesaplar vh on vh.musteri_id = k.musteri_id
--          inner join v_islemler vi on vi.hesap_id = vh.hesap_id
--          where vi.analiz_tarihi between '2026-07-03' and '2026-09-30'
--            and vi.islem_turu_kodu not in ('MAAS', 'FAIZ')
--            and not (vi.yon = 'giris'
--                     and vi.islem_turu_kodu in ('HAVALE', 'EFT', 'FAST')
--                     and coalesce(vi.kendi_hesabina, false) = false)
--          union
--          select kr.musteri_id
--          from kapsam k
--          inner join v_kartlar kr on kr.musteri_id = k.musteri_id
--          inner join v_kart_harcamalari kh on kh.kart_id = kr.kart_id
--          where kh.harcama_zamani::date between '2026-07-03' and '2026-09-30') a) as aktif_musteri,
--     (select round(sum(ortalama_aylik_tl), 2) from rakip_urunler
--      where odeme_duzeni = 'duzenli' and durum = 'devam ediyor') as aylik_tl;
-- Sonuç: 424 müşteri, 454 ürün, 30 müşterinin 2 ürünü var; aktif 1693 -> oran %25,04;
-- ayda 4.627.020,86 TL.

-- 2. Ürün türü, düzen ve durum (gözlem: kart ve kredi, ürün büyüklüğü)
-- select odeme_duzeni,
--        durum,
--        urun_turu,
--        count(*) as urun_sayisi,
--        count(distinct musteri_id) as musteri_sayisi,
--        round(sum(ortalama_aylik_tl), 2) as aylik_tl,
--        round(avg(ortalama_aylik_tl), 2) as urun_basi_ortalama_tl,
--        round((percentile_cont(0.5) within group (order by ortalama_aylik_tl))::numeric, 2) as medyan_tl
-- from rakip_urunler
-- group by odeme_duzeni, durum, urun_turu
-- order by odeme_duzeni, durum, urun_turu;
-- Sonuç (düzenli + devam): kart 319 ürün, 3,59 milyon TL/ay, ürün başı 11.259 TL (medyan 11.244);
-- kredi 135 ürün, 1,04 milyon TL/ay, ürün başı 7.670 TL (medyan 7.900). Düzensiz + devam 98, durmuş 8 + 15.

-- 3. Hangi bankalar (gözlem): düzenli ve devam eden ürünlerin aylık TL payı
-- select ru.banka_kodu,
--        vb.banka_adi,
--        count(*) filter (where ru.urun_turu = 'KART_BORCU_DIS') as kart_urun,
--        count(*) filter (where ru.urun_turu = 'KREDI_TAKSIT_DIS') as kredi_urun,
--        round(sum(ru.ortalama_aylik_tl), 2) as aylik_tl,
--        round(sum(ru.ortalama_aylik_tl) * 100.0 / sum(sum(ru.ortalama_aylik_tl)) over (), 2) as tl_payi
-- from rakip_urunler ru
-- inner join v_bankalar vb on vb.banka_kodu = ru.banka_kodu
-- where ru.odeme_duzeni = 'duzenli'
--   and ru.durum = 'devam ediyor'
-- group by ru.banka_kodu, vb.banka_adi
-- order by ru.banka_kodu;
-- Sonuç: Kuzey %44,26 (sadece kart), Liman %18,13 (kart + kredi), Defne %15,21 (sadece kredi),
-- Ege Yıldız %12,03, Pusula %10,36.

-- 4. Durum ölçütü (H4, E23): ay atlama sıklığı; her ay ödeyip ertesi ayı atlayanlar
-- select bu.urun_turu,
--        bu.ay,
--        count(*) as odeyen_urun,
--        count(*) filter (where sonraki.ay is null) as ertesi_ayi_atlayan,
--        round(count(*) filter (where sonraki.ay is null) * 100.0 / count(*), 2) as atlama_orani
-- from aylik_odemeler bu
-- left join aylik_odemeler sonraki
--     on sonraki.musteri_id = bu.musteri_id
--    and sonraki.urun_turu = bu.urun_turu
--    and sonraki.banka_kodu = bu.banka_kodu
--    and sonraki.ay = (bu.ay + interval '1 month')::date
-- where bu.ay < '2026-09-01'
-- group by bu.urun_turu, bu.ay
-- order by bu.urun_turu, bu.ay;
-- Eski ölçüt (sadece eylül): düzenli ama durmuş 43 ürünün 35'i ağustosta ödemiş
-- (rakip_urunler'de odeme_duzeni = 'duzenli' and son_odeme_ayi < '2026-09-01').
-- Sonuç: her ay ödeyenlerin kartta %9-13'ü, kredide %6-13'ü ertesi ayı atlıyor; ağustos -> eylül
-- kart %9,17, kredi %12,41 (diğer aylarla aynı seviye). Bu yüzden durum ölçütü son 2 ay.

-- 5. Düzensiz ama devam eden ürünler yeni mi (H3)
-- select count(*) as urun_sayisi,
--        count(*) filter (where ilk.ilk_odeme_ayi >= '2026-07-01') as son_3_ayda_baslayan,
--        count(*) filter (where vm.kayit_tarihi >= '2026-03-01') as mart_sonrasi_musteri
-- from rakip_urunler ru
-- inner join (
--     select musteri_id, urun_turu, banka_kodu, min(ay) as ilk_odeme_ayi
--     from aylik_odemeler
--     group by musteri_id, urun_turu, banka_kodu
-- ) ilk
--     on ilk.musteri_id = ru.musteri_id
--    and ilk.urun_turu = ru.urun_turu
--    and ilk.banka_kodu = ru.banka_kodu
-- inner join v_musteriler vm on vm.musteri_id = ru.musteri_id
-- where ru.odeme_duzeni = 'duzensiz'
--   and ru.durum = 'devam ediyor';
-- Sonuç: 98 ürünün 96'sı son 3 ayda başlamış, 94'ünün sahibi mart 2026'dan sonra müşteri olmuş.

-- 6. G1 ile karşılaştırma: kendi başka banka hesabına giden paranın bankası (aynı 6 ay)
-- select vi.karsi_banka_kodu as banka_kodu,
--        count(distinct vh.musteri_id) as musteri_sayisi,
--        round(sum(vi.tutar), 2) as giden_tl,
--        round(sum(vi.tutar) * 100.0 / sum(sum(vi.tutar)) over (), 2) as tl_payi
-- from kapsam k
-- inner join v_hesaplar vh on vh.musteri_id = k.musteri_id
-- inner join v_islemler vi on vi.hesap_id = vh.hesap_id
-- where vi.kendi_hesabina = true
--   and vi.yon = 'cikis'
--   and vi.analiz_tarihi between '2026-04-01' and '2026-09-30'
-- group by vi.karsi_banka_kodu
-- order by vi.karsi_banka_kodu;
-- Sonuç: Pusula %47,68, Liman %18,33, Kuzey %18,22, Ege Yıldız %15,76, Defne yok;
-- 6 ayda 77,1 milyon TL (ayda ~12,9 milyon). Rakip ürün ödemesinin bankaları farklı (en çok Kuzey).

-- 7. G2 grubuna göre ürün büyüklüğü (karşılaştırma, H1)
-- select ka.grup as ana_banka_grubu,
--        ru.urun_turu,
--        count(*) as urun_sayisi,
--        round(avg(ru.ortalama_aylik_tl), 2) as urun_basi_ortalama_tl,
--        round(sum(ru.ortalama_aylik_tl), 2) as aylik_tl
-- from rakip_urunler ru
-- inner join karne ka on ka.musteri_id = ru.musteri_id
-- where ru.odeme_duzeni = 'duzenli'
--   and ru.durum = 'devam ediyor'
-- group by ka.grup, ru.urun_turu
-- order by ka.grup, ru.urun_turu;
-- Sonuç: kart ürün başı ana 11.563, ikincil 11.315, pasif 10.956 TL (büyüklük gruba göre değişmiyor);
-- ikincil + kart 144 ürün, ayda 1.629.389 TL.

-- 8. Sızdıranlar parayı rakip ürünü ödemek için mi taşıyor (H2)
-- sızıntı grubu G1 fotoğrafıyla aynı: 90 günde >= 2 maaş, oran = sızıntı / maaş toplamı
-- select
--     case
--         when coalesce(s.sizinti_tl, 0) = 0 then 'yok'
--         when s.sizinti_tl * 100.0 / m.maas_toplam_tl < 50 then '%1-49'
--         else '%50+'
--     end as sizinti_grubu,
--     count(*) as maas_musterisi,
--     count(rm.musteri_id) as rakip_urunlu,
--     round(count(rm.musteri_id) * 100.0 / count(*), 2) as rakip_orani,
--     count(*) filter (where exists (
--         select 1
--         from rakip_urunler ru
--         inner join v_hesaplar vh on vh.musteri_id = ru.musteri_id
--         inner join v_islemler vi on vi.hesap_id = vh.hesap_id
--         where ru.musteri_id = m.musteri_id
--           and ru.odeme_duzeni = 'duzenli'
--           and ru.durum = 'devam ediyor'
--           and vi.kendi_hesabina = true
--           and vi.yon = 'cikis'
--           and vi.karsi_banka_kodu = ru.banka_kodu
--           and vi.analiz_tarihi between '2026-07-03' and '2026-09-30')) as ayni_bankaya_gonderen
-- from maas m
-- left join sizinti s on s.musteri_id = m.musteri_id
-- left join rakip_musteri rm on rm.musteri_id = m.musteri_id
-- where m.maas_sayisi >= 2
-- group by 1
-- order by 1;
-- maaş müşterisi olan / olmayan (ayrı sorgu, aynı yere):
-- select (coalesce(m.maas_sayisi, 0) >= 2) as maas_musterisi,
--        count(*) as musteri_sayisi,
--        round(count(rm.musteri_id) * 100.0 / count(*), 2) as rakip_orani
-- from karne ka
-- left join maas m on m.musteri_id = ka.musteri_id
-- left join rakip_musteri rm on rm.musteri_id = ka.musteri_id
-- group by 1;
-- Sonuç: rakip oranı %50+ %31,06, %1-49 %23,36, yok %25,39; %50+ ve rakip ürünlü 50 kişinin
-- 8'i maaşını rakip ürününün bankasına gönderiyor. Maaş müşterisi %26,41, değil %26,63.

